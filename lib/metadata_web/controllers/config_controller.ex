defmodule MetadataWeb.ConfigController do
  use Phoenix.Controller, formats: [:json]
  use OpenApiSpex.ControllerSpecs

  alias Metadata.Configs
  alias Metadata.Models.Config
  alias MetadataWeb.Schemas

  import MetadataWeb.ControllerHelpers, only: [fetch_config: 1, require_params: 2]

  action_fallback MetadataWeb.FallbackController

  tags ["configs"]

  operation :index,
    summary: "List all configs",
    responses: [ok: {"Config list", "application/json", Schemas.ConfigListResponse}]

  def index(conn, _params) do
    configs = Configs.list_configs()
    json(conn, %{data: Enum.map(configs, &serialize_config/1)})
  end

  operation :create,
    summary: "Create a config (optionally with an instance)",
    request_body: {"Config params", "application/json", Schemas.CreateConfigRequest},
    responses: [
      created: {"Config created", "application/json", Schemas.ConfigResponse},
      unprocessable_entity: {"Validation errors", "application/json", Schemas.ErrorResponse},
      bad_request: {"Bad request", "application/json", Schemas.ErrorResponse}
    ]

  def create(conn, params) do
    with {:ok, config_params} <- require_params(params, "config"),
         merged = merge_instance(config_params, params),
         {:ok, %Config{} = config} <- Configs.create_config(merged) do
      conn
      |> put_status(:created)
      |> json(%{data: serialize_config(config)})
    end
  end

  operation :show,
    summary: "Get a config by MAC",
    parameters: [mac: [in: :path, type: :string, description: "MAC address", required: true]],
    responses: [
      ok: {"Config", "application/json", Schemas.ConfigResponse},
      not_found: {"Not found", "application/json", Schemas.ErrorResponse}
    ]

  def show(conn, %{"mac" => mac}) do
    with {:ok, config} <- fetch_config(mac) do
      json(conn, %{data: serialize_config(config)})
    end
  end

  operation :update,
    summary: "Update a config by MAC",
    parameters: [mac: [in: :path, type: :string, description: "MAC address", required: true]],
    request_body: {"Config params", "application/json", Schemas.CreateConfigRequest},
    responses: [
      ok: {"Config updated", "application/json", Schemas.ConfigResponse},
      not_found: {"Not found", "application/json", Schemas.ErrorResponse},
      unprocessable_entity: {"Validation errors", "application/json", Schemas.ErrorResponse},
      bad_request: {"Bad request", "application/json", Schemas.ErrorResponse}
    ]

  def update(conn, %{"mac" => mac} = params) do
    with {:ok, config_params} <- require_params(params, "config"),
         {:ok, %Config{} = config} <- fetch_config(mac),
         merged = merge_instance(config_params, params),
         {:ok, %Config{} = updated} <- Configs.update_config(config, merged) do
      json(conn, %{data: serialize_config(updated)})
    end
  end

  operation :delete,
    summary: "Delete a config by MAC",
    parameters: [mac: [in: :path, type: :string, description: "MAC address", required: true]],
    responses: [
      no_content: "Deleted",
      not_found: {"Not found", "application/json", Schemas.ErrorResponse}
    ]

  def delete(conn, %{"mac" => mac}) do
    with {:ok, config} <- fetch_config(mac),
         {:ok, %Config{}} <- Configs.delete_config(config) do
      send_resp(conn, :no_content, "")
    end
  end

  # -- helpers --

  defp merge_instance(config_params, %{"instance" => instance_params}),
    do: Map.put(config_params, "instance", instance_params)

  defp merge_instance(config_params, _params), do: config_params

  @meta_fields ~w(id __meta__ config_mac config position inserted_at updated_at)a

  defp serialize_config(%Config{} = c) do
    base =
      c
      |> Map.from_struct()
      |> Map.drop([:__meta__, :inserted_at, :updated_at])

    has_many_keys = [:users, :groups, :write_files, :disk_setups, :fs_setups, :mount_entries]
    has_one_keys = [:ssh, :chpasswd, :phone_home, :power_state, :growpart, :resolv_conf, :ntp, :apt, :swap, :instance]

    base
    |> Map.merge(Map.new(has_many_keys, fn k -> {k, serialize_assoc_list(Map.get(base, k))} end))
    |> Map.merge(Map.new(has_one_keys, fn k -> {k, serialize_assoc(Map.get(base, k))} end))
    |> Map.put(:inserted_at, c.inserted_at)
    |> Map.put(:updated_at, c.updated_at)
  end

  defp serialize_assoc(nil), do: nil
  defp serialize_assoc(%Ecto.Association.NotLoaded{}), do: nil

  defp serialize_assoc(%{__struct__: _} = struct) do
    struct |> Map.from_struct() |> Map.drop(@meta_fields)
  end

  defp serialize_assoc_list(nil), do: []
  defp serialize_assoc_list(%Ecto.Association.NotLoaded{}), do: []

  defp serialize_assoc_list(list) when is_list(list) do
    Enum.map(list, fn item ->
      item |> Map.from_struct() |> Map.drop(@meta_fields)
    end)
  end
end
