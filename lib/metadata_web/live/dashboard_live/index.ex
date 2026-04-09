defmodule MetadataWeb.DashboardLive.Index do
  use MetadataWeb, :live_view

  alias Metadata.Configs
  alias Metadata.Instances
  alias Metadata.Provision.Tracker

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Metadata.PubSub, "instances")
      Phoenix.PubSub.subscribe(Metadata.PubSub, "configs")
    end

    {:ok, refresh(socket)}
  end

  @impl true
  # PubSub: any instance or config change ... refresh stats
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
    configs = Configs.list_configs()
    instances = Instances.list_instances()
    trackers = safe_list_active()

    socket
    |> assign(:page_title, "Dashboard")
    |> assign(:configs, configs)
    |> assign(:instances, instances)
    |> assign(:trackers, trackers)
    |> assign(:stats, compute_stats(configs, instances, trackers))
  end

  defp safe_list_active do
    Tracker.list_active()
  rescue
    _ -> []
  end

  defp compute_stats(configs, instances, trackers) do
    %{
      total_configs: length(configs),
      total_instances: length(instances),
      created: Enum.count(instances, &(&1.status == "created")),
      provisioned: Enum.count(instances, &(&1.status == "provisioned")),
      deployed: Enum.count(instances, &(&1.status == "deployed")),
      error: Enum.count(instances, &(&1.status == "error")),
      active_trackers: length(trackers)
    }
  end

  defp format_ms(nil), do: "-"
  defp format_ms(ms) when ms < 1000, do: "#{ms}ms"
  defp format_ms(ms) when ms < 60_000, do: "#{div(ms, 1000)}s"
  defp format_ms(ms), do: "#{div(ms, 60_000)}m #{rem(div(ms, 1000), 60)}s"
end
