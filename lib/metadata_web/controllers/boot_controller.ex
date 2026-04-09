defmodule MetadataWeb.BootController do
  use Phoenix.Controller, formats: [:json]
  use OpenApiSpex.ControllerSpecs

  require Logger

  alias Metadata.Boot
  alias Metadata.Boot.Palette
  alias Metadata.Boot.Response
  alias Metadata.Configs
  alias Metadata.Instances
  alias Metadata.Provision.Gates
  alias MetadataWeb.Schemas

  import MetadataWeb.ControllerHelpers, only: [require_mac: 1]

  action_fallback MetadataWeb.FallbackController

  tags ["boot"]

  # -- Swagger-documented JSON endpoints --

  operation :ipxe,
    summary: "iPXE boot script for a MAC",
    parameters: [mac: [in: :query, type: :string, description: "MAC address"]],
    responses: [ok: {"iPXE script", "text/plain", %OpenApiSpex.Schema{type: :string}}]

  def ipxe(conn, params) do
    mac = params["mac"]
    tftp_host = Application.get_env(:metadata, :tftp_host, "169.254.169.254")
    http_port = Application.get_env(:metadata, :port, 4000)

    response =
      if is_binary(mac) and mac != "" do
        case Instances.get_instance(mac) do
          nil ->
            Boot.fallback()

          %{status: s} when s != "created" ->
            Logger.info("MAC #{mac} status=#{s}, booting local disk")
            Boot.local_boot()

          _instance ->
            normalized = Metadata.Net.normalize_mac(mac)
            Metadata.Provision.Tracker.ensure_started(mac)

            case Metadata.Provision.Tracker.check_gate(normalized, "ipxe") do
              :proceed ->
                Boot.net_boot(mac, tftp_host, http_port)

              {:hold, reason} ->
                Logger.info("MAC #{mac} gate held at ipxe: #{reason}")
                Boot.gate_wait(mac, tftp_host, http_port)
            end
        end
      else
        Boot.fallback()
      end

    conn
    |> put_resp_content_type("text/plain")
    |> send_resp(200, Response.to_ipxe(response))
  end

  operation :splash,
    summary: "Initial iPXE splash script ... DHCP, coloured banner, chain to /boot/ipxe",
    parameters: [],
    responses: [ok: {"iPXE script", "text/plain", %OpenApiSpex.Schema{type: :string}}]

  def splash(conn, _params) do
    tftp_host = Application.get_env(:metadata, :tftp_host, "169.254.169.254")
    http_port = Application.get_env(:metadata, :port, 4000)
    %{color: c, reset: r} = Palette.random()

    script = """
    #!ipxe
    dhcp
    echo #{c}                                              #{r}
    echo #{c}    \u2708  thanks for flying with us            #{r}
    echo #{c}                                              #{r}
    echo #{c}    MAC : ${mac}                              #{r}
    echo #{c}    IP  : ${ip}                               #{r}
    echo #{c}                                              #{r}
    echo
    chain --autofree http://#{tftp_host}:#{http_port}/boot/ipxe?mac=${mac}
    """

    conn
    |> put_resp_content_type("text/plain")
    |> send_resp(200, script)
  end

  operation :config,
    summary: "Boot config for provisioning script ... image + distro + hostname",
    parameters: [mac: [in: :query, type: :string, description: "MAC address", required: true]],
    responses: [
      ok: {"Boot config", "application/json", Schemas.BootConfigResponse},
      bad_request: {"Missing MAC", "application/json", Schemas.ErrorResponse},
      not_found: {"Not found", "application/json", Schemas.ErrorResponse}
    ]

  def config(conn, params) do
    with {:ok, mac} <- require_mac(params),
         {:ok, instance} <- fetch_instance_for_boot(mac) do
      hostname =
        case Configs.get_config(mac) do
          %{hostname: h} when is_binary(h) and h != "" -> h
          _ -> nil
        end

      json(conn, %{distro: instance.distro, image_url: instance.image_url, hostname: hostname})
    end
  end

  operation :provisioned,
    summary: "Mark MAC as provisioned ... ephemeral image wrote disk",
    parameters: [mac: [in: :query, type: :string, description: "MAC address", required: true]],
    responses: [
      ok: {"Provisioned", "application/json", Schemas.StatusResponse},
      bad_request: {"Missing MAC", "application/json", Schemas.ErrorResponse},
      not_found: {"Not found", "application/json", Schemas.ErrorResponse},
      unprocessable_entity: {"Validation errors", "application/json", Schemas.ErrorResponse}
    ]

  def provisioned(conn, params) do
    with {:ok, mac} <- require_mac(params),
         {:ok, instance} <- mac |> Instances.mark_provisioned() |> tag_not_found(mac) do
      Logger.info("MAC #{mac} marked as provisioned")
      json(conn, %{status: "provisioned", config_mac: instance.config_mac})
    end
  end

  operation :deployed,
    summary: "Mark MAC as deployed ... cloud-init completed on target OS",
    parameters: [mac: [in: :query, type: :string, description: "MAC address", required: true]],
    responses: [
      ok: {"Deployed", "application/json", Schemas.StatusResponse},
      bad_request: {"Missing MAC", "application/json", Schemas.ErrorResponse},
      not_found: {"Not found", "application/json", Schemas.ErrorResponse},
      unprocessable_entity: {"Validation errors", "application/json", Schemas.ErrorResponse}
    ]

  def deployed(conn, params) do
    with {:ok, mac} <- require_mac(params),
         {:ok, instance} <- mac |> Instances.mark_deployed() |> tag_not_found(mac) do
      Logger.info("MAC #{mac} marked as deployed")
      normalized = Metadata.Net.normalize_mac(mac)
      Phoenix.PubSub.broadcast(Metadata.PubSub, "provision:#{normalized}", {:provision_complete, mac})
      json(conn, %{status: "deployed", config_mac: instance.config_mac})
    end
  end

  operation :progress,
    summary: "Report provisioning script progress",
    parameters: [mac: [in: :query, type: :string, description: "MAC address", required: true]],
    request_body: {"Stage", "application/json", Schemas.ProgressRequest},
    responses: [
      ok: {"Progress recorded", "application/json", Schemas.ProgressResponse},
      bad_request: {"Missing MAC or stage", "application/json", Schemas.ErrorResponse},
      not_found: {"Not found", "application/json", Schemas.ErrorResponse}
    ]

  def progress(conn, params) do
    with {:ok, mac} <- require_mac(params),
         {:ok, stage} <- require_stage(params),
         {:ok, instance} <- mac |> Instances.update_provision_stage(stage) |> tag_not_found(mac) do
      Logger.info("MAC #{mac} provision script reached #{stage}")

      normalized = Metadata.Net.normalize_mac(mac)
      Phoenix.PubSub.broadcast(Metadata.PubSub, "provision:#{normalized}", {:provision_event, %{
        subsystem: :script,
        event: stage,
        detail: "provisioning script progress",
        timestamp: DateTime.utc_now()
      }})

      json(conn, %{
        provision_stage: instance.provision_stage,
        config_mac: instance.config_mac
      })
    end
  end

  operation :reset,
    summary: "Reset MAC to created for re-provisioning ... flushes history, kills tracker",
    parameters: [mac: [in: :query, type: :string, description: "MAC address", required: true]],
    responses: [
      ok: {"Reset", "application/json", Schemas.StatusResponse},
      bad_request: {"Missing MAC", "application/json", Schemas.ErrorResponse},
      not_found: {"Not found", "application/json", Schemas.ErrorResponse},
      unprocessable_entity: {"Validation errors", "application/json", Schemas.ErrorResponse}
    ]

  def reset(conn, params) do
    with {:ok, mac} <- require_mac(params),
         {:ok, instance} <- mac |> Instances.reset_instance() |> tag_not_found(mac) do
      Logger.info("MAC #{mac} reset to created for re-provisioning")
      json(conn, %{status: "created", config_mac: instance.config_mac})
    end
  end

  operation :error,
    summary: "Mark MAC as error ... provisioning script exhausted retries",
    parameters: [mac: [in: :query, type: :string, description: "MAC address", required: true]],
    responses: [
      ok: {"Error status set", "application/json", Schemas.StatusResponse},
      bad_request: {"Missing MAC", "application/json", Schemas.ErrorResponse},
      not_found: {"Not found", "application/json", Schemas.ErrorResponse},
      unprocessable_entity: {"Validation errors", "application/json", Schemas.ErrorResponse}
    ]

  def error(conn, params) do
    with {:ok, mac} <- require_mac(params),
         {:ok, instance} <- mac |> Instances.mark_error() |> tag_not_found(mac) do
      Logger.error("MAC #{mac} provisioning failed ... status set to error, provision_stage=#{instance.provision_stage}")
      json(conn, %{status: "error", config_mac: instance.config_mac})
    end
  end

  # -- gate control --

  operation :gate,
    summary: "Script gate check ... returns proceed or hold",
    parameters: [
      mac: [in: :query, type: :string, description: "MAC address", required: true],
      stage: [in: :query, type: :string, description: "Stage about to execute", required: true]
    ],
    responses: [
      ok: {"Gate response", "application/json", %OpenApiSpex.Schema{type: :object}},
      bad_request: {"Missing params", "application/json", Schemas.ErrorResponse}
    ]

  def gate(conn, params) do
    with {:ok, mac} <- require_mac(params),
         {:ok, stage} <- require_stage(params) do
      normalized = Metadata.Net.normalize_mac(mac)
      Metadata.Provision.Tracker.ensure_started(mac)

      case Metadata.Provision.Tracker.check_gate(normalized, stage) do
        :proceed ->
          json(conn, %{action: "proceed"})

        {:hold, reason} ->
          json(conn, %{action: "hold", reason: reason})
      end
    end
  end

  operation :hold,
    summary: "Set gate to held for a MAC ... pauses script at next gate check",
    parameters: [mac: [in: :query, type: :string, description: "MAC address", required: true]],
    request_body: {"Hold options", "application/json", %OpenApiSpex.Schema{type: :object}},
    responses: [
      ok: {"Held", "application/json", %OpenApiSpex.Schema{type: :object}},
      bad_request: {"Missing MAC", "application/json", Schemas.ErrorResponse},
      not_found: {"No tracker", "application/json", Schemas.ErrorResponse}
    ]

  def hold(conn, params) do
    with {:ok, mac} <- require_mac(params) do
      normalized = Metadata.Net.normalize_mac(mac)
      Metadata.Provision.Tracker.ensure_started(mac)

      opts = build_hold_opts(params)

      case Metadata.Provision.Tracker.hold(normalized, opts) do
        :ok ->
          json(conn, %{status: "held", mac: normalized})

        {:error, :not_found} ->
          {:error, {:not_found, "no tracker for mac #{mac}"}}
      end
    end
  end

  operation :resume,
    summary: "Release gate for a MAC ... script proceeds on next check",
    parameters: [mac: [in: :query, type: :string, description: "MAC address", required: true]],
    responses: [
      ok: {"Released", "application/json", %OpenApiSpex.Schema{type: :object}},
      bad_request: {"Missing MAC", "application/json", Schemas.ErrorResponse},
      not_found: {"No tracker", "application/json", Schemas.ErrorResponse}
    ]

  def resume(conn, params) do
    with {:ok, mac} <- require_mac(params) do
      normalized = Metadata.Net.normalize_mac(mac)

      case Metadata.Provision.Tracker.resume(normalized) do
        :ok ->
          json(conn, %{status: "open", mac: normalized})

        {:error, :not_found} ->
          {:error, {:not_found, "no tracker for mac #{mac}"}}
      end
    end
  end

  # -- private helpers --

  defp require_stage(%{"stage" => stage}) when is_binary(stage) and stage != "", do: {:ok, stage}
  defp require_stage(_), do: {:error, {:bad_request, "expected {\"stage\": \"...\"}"}}

  defp fetch_instance_for_boot(mac) do
    case Instances.get_instance(mac) do
      nil -> {:error, {:not_found, "no instance for mac #{mac}"}}
      instance -> {:ok, instance}
    end
  end

  defp tag_not_found({:error, :not_found}, mac), do: {:error, {:not_found, "no instance for mac #{mac}"}}
  defp tag_not_found(other, _mac), do: other

  defp build_hold_opts(params) do
    []
    |> maybe_add_stage(params)
    |> maybe_add_reason(params)
  end

  defp maybe_add_stage(opts, %{"stage" => stage}) when is_binary(stage) do
    case Gates.safe_to_atom(stage) do
      nil -> opts
      atom -> [{:stage, atom} | opts]
    end
  end
  defp maybe_add_stage(opts, _), do: opts

  defp maybe_add_reason(opts, %{"reason" => reason}) when is_binary(reason), do: [{:reason, reason} | opts]
  defp maybe_add_reason(opts, _), do: opts
end
