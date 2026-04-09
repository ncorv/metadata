defmodule MetadataWeb.DashboardLive.Provisioning do
  use MetadataWeb, :live_view

  alias Metadata.Instances
  alias Metadata.Provision.Tracker
  alias Metadata.Provision.Gates

  @tracker_stages [
    "idle", "pxe_discover", "pxe_offer", "pxe_ack", "tftp_boot",
    "ipxe_chain", "cloud_init", "provisioned", "rebooting",
    "cloud_init_target", "deployed"
  ]

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Metadata.PubSub, "instances")
      # Poll for tracker process stats every 2s (tracker state isn't in DB)
      :timer.send_interval(2000, self(), :refresh_trackers)
    end

    {:ok,
     socket
     |> assign(:page_title, "Provisioning")
     |> assign(:tracker_stages, @tracker_stages)
     |> assign(:gate_stages, Gates.select_options())
     |> assign(:trackers, load_trackers())
     |> assign(:error_instances, load_error_instances())}
  end

  @impl true
  # Timer: refresh tracker process stats (in-memory, not broadcast-able)
  def handle_info(:refresh_trackers, socket) do
    trackers = load_trackers()

    socket =
      Enum.reduce(trackers, socket, fn t, acc ->
        mac = Metadata.Net.normalize_mac(t.mac)

        acc
        |> push_event("pipeline-update-#{mac}", %{
          stages: @tracker_stages,
          current: to_string(t.stage),
          gate: nil
        })
        |> push_event("timeline-update-#{mac}", %{
          transitions: format_transitions(t[:transitions] || []),
          events: format_events(t[:last_events] || [])
        })
      end)

    {:noreply, assign(socket, :trackers, trackers)}
  end

  # PubSub: instance state changed ... refresh error list and trackers
  def handle_info({event, _}, socket)
      when event in [
             :instance_created,
             :instance_updated,
             :instance_deleted,
             :instance_reset,
             :instance_status_changed
           ] do
    {:noreply,
     socket
     |> assign(:trackers, load_trackers())
     |> assign(:error_instances, load_error_instances())}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  @impl true
  def handle_event("reset", %{"mac" => mac}, socket) do
    case Instances.reset_instance(mac) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, "Instance #{mac} reset")
         |> assign(:trackers, load_trackers())
         |> assign(:error_instances, load_error_instances())}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Reset failed")}
    end
  end

  def handle_event("hold", %{"mac" => mac} = params, socket) do
    stage = params["stage"]

    opts =
      case stage do
        nil  -> []
        ""   -> []
        s    ->
          case Gates.safe_to_atom(s) do
            nil -> []
            atom -> [stage: atom]
          end
      end

    label =
      case stage do
        nil -> "immediately"
        ""  -> "immediately"
        s   -> "at #{s}"
      end

    case Tracker.hold(mac, opts) do
      :ok ->
        {:noreply, put_flash(socket, :info, "Gate armed #{label} for #{mac}")}

      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, "No tracker for #{mac}")}

      _ ->
        {:noreply, put_flash(socket, :error, "Hold failed")}
    end
  rescue
    _ -> {:noreply, put_flash(socket, :error, "Hold not available (tracker may not support gates yet)")}
  end

  def handle_event("resume", %{"mac" => mac}, socket) do
    case Tracker.resume(mac) do
      :ok ->
        {:noreply, put_flash(socket, :info, "Gate released for #{mac}")}

      _ ->
        {:noreply, put_flash(socket, :error, "Resume failed")}
    end
  rescue
    _ -> {:noreply, put_flash(socket, :error, "Resume not available")}
  end

  defp load_trackers do
    Tracker.list_active()
  rescue
    _ -> []
  end

  defp load_error_instances do
    Instances.list_instances()
    |> Enum.filter(&(&1.status == "error"))
  end

  defp format_ms(nil), do: "-"
  defp format_ms(ms) when ms < 1000, do: "#{ms}ms"
  defp format_ms(ms) when ms < 60_000, do: "#{div(ms, 1000)}s"
  defp format_ms(ms), do: "#{div(ms, 60_000)}m #{rem(div(ms, 1000), 60)}s"

  defp format_transitions(transitions) do
    Enum.map(transitions, fn t ->
      %{
        from: to_string(Map.get(t, :from, "")),
        to: to_string(Map.get(t, :to, "")),
        at: to_string(Map.get(t, :at, "")),
        held_for_ms: Map.get(t, :held_for_ms),
        attempts_at_stage: Map.get(t, :attempts_at_stage, 0),
        forced: Map.get(t, :forced, false)
      }
    end)
  end

  defp format_events(events) do
    Enum.map(events, fn e ->
      %{
        subsystem: to_string(Map.get(e, :subsystem, "")),
        event: to_string(Map.get(e, :event, "")),
        detail: Map.get(e, :detail, ""),
        timestamp: to_string(Map.get(e, :timestamp, Map.get(e, :received_at, "")))
      }
    end)
  end
end
