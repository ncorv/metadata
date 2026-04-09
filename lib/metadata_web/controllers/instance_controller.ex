defmodule MetadataWeb.InstanceController do
  use Phoenix.Controller, formats: [:json]
  use OpenApiSpex.ControllerSpecs

  alias Metadata.Instances
  alias Metadata.Models.Instance
  alias MetadataWeb.Schemas

  import MetadataWeb.ControllerHelpers, only: [fetch_instance: 1, require_params: 2]

  action_fallback MetadataWeb.FallbackController

  tags ["instances"]

  operation :index,
    summary: "List all instances",
    responses: [ok: {"Instance list", "application/json", Schemas.InstanceListResponse}]

  def index(conn, _params) do
    instances = Instances.list_instances()
    json(conn, %{data: Enum.map(instances, &serialize_instance/1)})
  end

  operation :show,
    summary: "Get an instance by MAC",
    parameters: [mac: [in: :path, type: :string, description: "MAC address", required: true]],
    responses: [
      ok: {"Instance", "application/json", Schemas.InstanceResponse},
      not_found: {"Not found", "application/json", Schemas.ErrorResponse}
    ]

  def show(conn, %{"mac" => mac}) do
    with {:ok, instance} <- fetch_instance(mac) do
      json(conn, %{data: serialize_instance(instance)})
    end
  end

  operation :update,
    summary: "Update an instance by MAC",
    parameters: [mac: [in: :path, type: :string, description: "MAC address", required: true]],
    request_body: {"Instance params", "application/json", Schemas.UpdateInstanceRequest},
    responses: [
      ok: {"Instance updated", "application/json", Schemas.InstanceResponse},
      not_found: {"Not found", "application/json", Schemas.ErrorResponse},
      unprocessable_entity: {"Validation errors", "application/json", Schemas.ErrorResponse},
      bad_request: {"Bad request", "application/json", Schemas.ErrorResponse}
    ]

  def update(conn, %{"mac" => mac} = params) do
    with {:ok, instance_params} <- require_params(params, "instance"),
         {:ok, %Instance{} = instance} <- fetch_instance(mac),
         {:ok, %Instance{} = updated} <- Instances.update_instance(instance, instance_params) do
      json(conn, %{data: serialize_instance(updated)})
    end
  end

  operation :delete,
    summary: "Delete an instance by MAC",
    parameters: [mac: [in: :path, type: :string, description: "MAC address", required: true]],
    responses: [
      no_content: "Deleted",
      not_found: {"Not found", "application/json", Schemas.ErrorResponse}
    ]

  def delete(conn, %{"mac" => mac}) do
    with {:ok, instance} <- fetch_instance(mac),
         {:ok, _} <- Instances.delete_instance(instance) do
      send_resp(conn, :no_content, "")
    end
  end

  # -- helpers --

  defp serialize_instance(%Instance{} = i) do
    %{
      config_mac: i.config_mac,
      distro: i.distro,
      image_url: i.image_url,
      status: i.status,
      provision_stage: i.provision_stage,
      inserted_at: i.inserted_at,
      updated_at: i.updated_at
    }
  end
end
