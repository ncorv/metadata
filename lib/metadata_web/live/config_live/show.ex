defmodule MetadataWeb.ConfigLive.Show do
  use MetadataWeb, :live_view

  alias Metadata.Configs

  @impl true
  def mount(%{"mac" => mac}, _session, socket) do
    config = Configs.get_config(mac)

    if config do
      normalized = Metadata.Models.Config.do_normalize_mac(mac)

      if connected?(socket) do
        Phoenix.PubSub.subscribe(Metadata.PubSub, "config:#{normalized}")
        Phoenix.PubSub.subscribe(Metadata.PubSub, "instance:#{normalized}")
      end

      {:ok,
       socket
       |> assign(:page_title, "Config #{mac}")
       |> assign(:mac, normalized)
       |> assign(:config, config)}
    else
      {:ok,
       socket
       |> put_flash(:error, "Config not found")
       |> push_navigate(to: ~p"/dashboard/configs")}
    end
  end

  @impl true
  def handle_event("delete", _, socket) do
    {:ok, _} = Configs.delete_config(socket.assigns.config)

    {:noreply,
     socket
     |> put_flash(:info, "Config deleted")
     |> push_navigate(to: ~p"/dashboard/configs")}
  end

  @impl true
  # PubSub: config updated ... reload
  def handle_info({:config_updated, config}, socket) do
    {:noreply, assign(socket, :config, config)}
  end

  # PubSub: config deleted elsewhere ... redirect
  def handle_info({:config_deleted, _}, socket) do
    {:noreply,
     socket
     |> put_flash(:info, "Config was deleted")
     |> push_navigate(to: ~p"/dashboard/configs")}
  end

  # PubSub: instance changed ... reload config to get fresh instance status
  def handle_info({event, _}, socket)
      when event in [
             :instance_created,
             :instance_updated,
             :instance_deleted,
             :instance_status_changed,
             :instance_reset
           ] do
    {:noreply, assign(socket, :config, Configs.get_config(socket.assigns.mac))}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  defp show_list(nil), do: "-"
  defp show_list([]), do: "-"
  defp show_list(items) when is_list(items), do: Enum.join(items, ", ")

  defp show_bool(true), do: "Yes"
  defp show_bool(_), do: "No"

end
