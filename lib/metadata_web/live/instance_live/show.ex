defmodule MetadataWeb.InstanceLive.Show do
  use MetadataWeb, :live_view

  alias Metadata.Instances
  alias Metadata.Configs

  @impl true
  def mount(%{"mac" => mac}, _session, socket) do
    instance = Instances.get_instance(mac)

    if instance do
      config = Configs.get_config(mac)
      normalized = Metadata.Net.normalize_mac(mac)

      if connected?(socket) do
        Phoenix.PubSub.subscribe(Metadata.PubSub, "instance:#{normalized}")
        Phoenix.PubSub.subscribe(Metadata.PubSub, "provision:#{normalized}")
        Phoenix.PubSub.subscribe(Metadata.PubSub, "config:#{normalized}")
      end

      {:ok,
       socket
       |> assign(:page_title, "Instance #{mac}")
       |> assign(:mac, normalized)
       |> assign(:instance, instance)
       |> assign(:config, config)
       |> assign(:tracker_status, get_tracker_status(mac))}
    else
      {:ok,
       socket
       |> put_flash(:error, "Instance not found")
       |> push_navigate(to: ~p"/dashboard/instances")}
    end
  end

  @impl true
  def handle_event("delete", _, socket) do
    {:ok, _} = Instances.delete_instance(socket.assigns.instance)

    {:noreply,
     socket
     |> put_flash(:info, "Instance deleted")
     |> push_navigate(to: ~p"/dashboard/instances")}
  end

  def handle_event("reset", _, socket) do
    case Instances.reset_instance(socket.assigns.instance.config_mac) do
      {:ok, instance} ->
        {:noreply,
         socket
         |> put_flash(:info, "Instance reset")
         |> assign(:instance, instance)
         |> assign(:tracker_status, nil)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Reset failed")}
    end
  end

  @impl true
  # PubSub: instance changed ... reload from DB
  def handle_info({event, _}, socket)
      when event in [
             :instance_updated,
             :instance_status_changed,
             :instance_reset,
             :provision_event,
             :provision_complete
           ] do
    {:noreply, reload(socket)}
  end

  # PubSub: config changed ... reload config
  def handle_info({event, _}, socket)
      when event in [:config_updated, :config_deleted] do
    mac = socket.assigns.mac
    {:noreply, assign(socket, :config, Configs.get_config(mac))}
  end

  # PubSub: instance deleted ... redirect away
  def handle_info({:instance_deleted, _}, socket) do
    {:noreply,
     socket
     |> put_flash(:info, "Instance was deleted")
     |> push_navigate(to: ~p"/dashboard/instances")}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  defp reload(socket) do
    mac = socket.assigns.mac
    instance = Instances.get_instance(mac)

    socket
    |> assign(:instance, instance || socket.assigns.instance)
    |> assign(:tracker_status, get_tracker_status(mac))
  end

  defp get_tracker_status(mac) do
    Metadata.Provision.Tracker.status(mac)
  rescue
    _ -> nil
  end

  defp format_ms(nil), do: "-"
  defp format_ms(ms) when ms < 1000, do: "#{ms}ms"
  defp format_ms(ms) when ms < 60_000, do: "#{div(ms, 1000)}s"
  defp format_ms(ms), do: "#{div(ms, 60_000)}m #{rem(div(ms, 1000), 60)}s"

end
