defmodule MetadataWeb.InstanceLive.Index do
  use MetadataWeb, :live_view

  alias Metadata.Instances
  alias Metadata.Configs
  alias Metadata.Models.Instance

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Metadata.PubSub, "instances")
      Phoenix.PubSub.subscribe(Metadata.PubSub, "configs")
    end

    {:ok,
     socket
     |> assign(:instances, list_instances())
     |> assign(:configs, Configs.list_configs())}
  end

  @impl true
  def handle_params(params, _url, socket) do
    {:noreply, apply_action(socket, socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :index, _params) do
    socket
    |> assign(:page_title, "Instances")
    |> assign(:instance, nil)
  end

  defp apply_action(socket, :new, _params) do
    socket
    |> assign(:page_title, "New Instance")
    |> assign(:instance, %Instance{})
  end

  defp apply_action(socket, :edit, %{"mac" => mac}) do
    instance = Instances.get_instance(mac)

    if instance do
      socket
      |> assign(:page_title, "Edit Instance")
      |> assign(:instance, instance)
    else
      socket
      |> put_flash(:error, "Instance not found")
      |> push_navigate(to: ~p"/dashboard/instances")
    end
  end

  @impl true
  def handle_event("delete", %{"mac" => mac}, socket) do
    case Instances.get_instance(mac) do
      nil ->
        {:noreply, put_flash(socket, :error, "Instance not found")}

      instance ->
        {:ok, _} = Instances.delete_instance(instance)

        {:noreply,
         socket
         |> put_flash(:info, "Instance deleted")
         |> assign(:instances, list_instances())}
    end
  end

  def handle_event("reset", %{"mac" => mac}, socket) do
    case Instances.reset_instance(mac) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, "Instance reset to created")
         |> assign(:instances, list_instances())}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Reset failed")}
    end
  end

  @impl true
  def handle_info({MetadataWeb.InstanceLive.FormComponent, {:saved, _instance}}, socket) do
    {:noreply, refresh(socket)}
  end

  # PubSub: instance or config changed ... refresh the table
  def handle_info({event, _}, socket)
      when event in [
             :instance_created,
             :instance_updated,
             :instance_deleted,
             :instance_reset,
             :instance_status_changed,
             :config_created,
             :config_updated,
             :config_deleted
           ] do
    {:noreply, refresh(socket)}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  defp refresh(socket) do
    socket
    |> assign(:instances, list_instances())
    |> assign(:configs, Configs.list_configs())
  end

  defp list_instances do
    Instances.list_instances()
    |> Metadata.Repo.preload(:config)
  end

  defp hostname(instance) do
    case instance.config do
      %{hostname: h} when is_binary(h) and h != "" -> h
      _ -> "-"
    end
  end

  defp truncate(nil, _), do: "-"
  defp truncate(str, max) when byte_size(str) <= max, do: str
  defp truncate(str, max), do: String.slice(str, 0, max) <> "..."

end
