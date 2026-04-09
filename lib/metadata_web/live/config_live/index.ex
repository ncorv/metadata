defmodule MetadataWeb.ConfigLive.Index do
  use MetadataWeb, :live_view

  alias Metadata.Configs
  alias Metadata.Models.Config

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Metadata.PubSub, "configs")
      Phoenix.PubSub.subscribe(Metadata.PubSub, "instances")
    end

    {:ok, assign(socket, :configs, list_configs())}
  end

  @impl true
  def handle_params(params, _url, socket) do
    {:noreply, apply_action(socket, socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :index, _params) do
    socket
    |> assign(:page_title, "Configs")
    |> assign(:config, nil)
  end

  defp apply_action(socket, :new, _params) do
    socket
    |> assign(:page_title, "New Config")
    |> assign(:config, %Config{})
  end

  defp apply_action(socket, :edit, %{"mac" => mac}) do
    config = Configs.get_config(mac)

    if config do
      socket
      |> assign(:page_title, "Edit Config")
      |> assign(:config, config)
    else
      socket
      |> put_flash(:error, "Config not found")
      |> push_navigate(to: ~p"/dashboard/configs")
    end
  end

  # ── Expand YAML: re-render the full template with the user's current values ──
  # The JS hook pushes the minimal YAML it has; we parse it, apply it to a
  # throwaway Config struct (never persisted), run to_full_template, and push
  # the expanded result back.  This is the sole source of truth for the
  # expanded form ... no client-side template merging needed.
  @impl true
  def handle_event("expand_yaml", %{"yaml" => yaml}, socket) do
    base   = socket.assigns[:config] || %Metadata.Models.Config{}
    mac    = base.mac || "000000000000"

    expanded =
      with {:ok, params} <- Metadata.YamlConfigParser.parse(yaml, mac),
           pseudo        <- build_pseudo_config(base, params) do
        Metadata.CloudInitSerializer.to_full_template(pseudo)
      else
        _ -> Metadata.CloudInitSerializer.to_full_template(base)
      end

    {:noreply, push_event(socket, "expanded_yaml", %{yaml: expanded})}
  end

  def handle_event("delete", %{"mac" => mac}, socket) do
    config = Configs.get_config(mac)

    if config do
      {:ok, _} = Configs.delete_config(config)

      {:noreply,
       socket
       |> put_flash(:info, "Config deleted")
       |> assign(:configs, list_configs())}
    else
      {:noreply, put_flash(socket, :error, "Config not found")}
    end
  end

  @impl true
  def handle_info({MetadataWeb.ConfigLive.FormComponent, {:saved, _config, flash_msg}}, socket) do
    {:noreply,
     socket
     |> put_flash(:info, flash_msg)
     |> push_patch(to: ~p"/dashboard/configs")
     |> assign(:configs, list_configs())}
  end

  # PubSub: config or instance changed ... refresh the table
  def handle_info({event, _}, socket)
      when event in [
             :config_created,
             :config_updated,
             :config_deleted,
             :instance_created,
             :instance_updated,
             :instance_deleted,
             :instance_status_changed,
             :instance_reset
           ] do
    {:noreply, assign(socket, :configs, list_configs())}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  # Build a transient (never-persisted) Config struct that has the user's
  # current editor values applied on top of the existing DB struct.  Using
  # apply_changes means associations (users, groups, ...) are materialised from
  # the changeset so to_full_template can render them.
  defp build_pseudo_config(base, params) do
    base
    |> Metadata.Models.Config.changeset(params)
    |> Ecto.Changeset.apply_changes()
  end

  defp list_configs, do: Configs.list_configs()

  defp instance_status(config) do
    case config.instance do
      %{status: s} -> s
      _ -> nil
    end
  end

end
