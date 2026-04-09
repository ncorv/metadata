defmodule MetadataWeb.Stream do
  @moduledoc """
  Server-Sent Events endpoint for watching a provisioning lifecycle.

      GET /boot/stream?mac=52:54:00:39:2b:a8

  On connect, replays all history for the MAC from DHCP, TFTP, and HTTP
  buffers in chronological order (using `Metadata.Provision.trace/1`).
  Then subscribes to PubSub and forwards live events as they arrive.

  The stream closes when the target machine calls `POST /boot/deployed`,
  which broadcasts `{:provision_complete, mac}` on PubSub. If the instance
  is already in `deployed` status on connect, the stream replays history
  and closes immediately.

  The stream also closes automatically after `@max_keepalives` consecutive
  keepalive ticks (default 60 = 30 minutes at 30s intervals) or if a chunk
  write fails (client disconnected).

  Each event is newline-delimited JSON in SSE format:

      data: {"stage":"tftp_boot","subsystem":"tftp","event":"ipxe.efi transfer complete",...}

  ## Stages

      waiting_for_pxe → pxe_handshake_complete → tftp_boot → ipxe_chain →
      provisioned → reboot → cloud_init_target → deployed

  ## curl

      curl -N "http://metadata.vm.piss.tech:4000/boot/stream?mac=525400392ba8"

  """

  import Plug.Conn
  require Logger

  alias Metadata.Net

  # 60 keepalives × 30s = 30 minutes max idle before auto-close
  @max_keepalives 60

  @doc "Plug-compatible call. Expects conn with query param `mac`."
  def call(conn) do
    conn = fetch_query_params(conn)
    mac_raw = conn.query_params["mac"]

    if is_nil(mac_raw) or mac_raw == "" do
      conn
      |> put_resp_content_type("text/plain")
      |> send_resp(400, "mac query parameter is required")
    else
      normalized = Net.normalize_mac(mac_raw)
      formatted = Net.format_mac(normalized)
      topic = "provision:#{normalized}"

      # subscribe before replay so we don't miss events between replay and subscribe
      Phoenix.PubSub.subscribe(Metadata.PubSub, topic)

      # monitor PubSub so we detect if it crashes and restarts (subscriptions lost)
      _pubsub_ref = Process.monitor(Process.whereis(Metadata.PubSub))

      # also subscribe to TFTP IP-based topics for any IPs seen for this MAC
      tftp_topics = subscribe_tftp_topics(formatted)

      all_topics = [topic | tftp_topics]

      conn =
        conn
        |> put_resp_content_type("text/event-stream")
        |> put_resp_header("cache-control", "no-cache")
        |> put_resp_header("connection", "keep-alive")
        |> put_resp_header("x-accel-buffering", "no")
        |> send_chunked(200)

      # send connected banner
      {status, conn} = send_sse(conn, %{
        stage: :connected,
        event: "stream opened",
        mac: formatted,
        timestamp: DateTime.utc_now()
      })

      if status == :error do
        unsubscribe_all(all_topics)
        conn
      else
        # check if already deployed ... if so, replay and close
        already_deployed = instance_deployed?(mac_raw)

        # replay history
        {conn, last_stage} = replay_history(conn, mac_raw)

        if already_deployed do
          {_status, conn} = send_sse(conn, %{
            stage: :deployed,
            event: "stream complete ... instance already deployed",
            mac: formatted,
            timestamp: DateTime.utc_now()
          })

          unsubscribe_all(all_topics)
          conn
        else
          # send ready banner and enter live loop
          {status, conn} = send_sse(conn, %{
            stage: :live,
            event: "history replay complete, streaming live events",
            mac: formatted,
            timestamp: DateTime.utc_now()
          })

          if status == :error do
            unsubscribe_all(all_topics)
            conn
          else
            stream_loop(conn, %{
              topic: topic,
              tftp_topics: tftp_topics,
              all_topics: all_topics,
              mac: formatted,
              normalized: normalized,
              last_stage: last_stage,
              keepalive_count: 0
            })
          end
        end
      end
    end
  end

  # -- instance status check --

  defp instance_deployed?(mac) do
    case Metadata.Instances.get_instance(mac) do
      %{status: "deployed"} -> true
      _ -> false
    end
  rescue
    _ -> false
  end

  # -- replay --

  defp replay_history(conn, mac) do
    %{timeline: timeline} = Metadata.Provision.trace(mac)

    Enum.reduce(timeline, {conn, nil}, fn entry, {conn, last_stage} ->
      stage = detect_stage(entry)

      {_status, conn} =
        if stage do
          send_sse(conn, %{stage: stage, event: "stage_transition", timestamp: entry.at})
        else
          {:ok, conn}
        end

      {_status, conn} = send_sse(conn, %{
        subsystem: entry.subsystem,
        event: entry.event,
        detail: entry.detail,
        elapsed: entry.elapsed,
        timestamp: entry.at,
        replay: true
      })

      {conn, stage || last_stage}
    end)
  end

  # -- live loop --

  defp stream_loop(conn, state) do
    receive do
      {:provision_complete, _mac} ->
        # terminal signal ... cloud-init completed on target OS
        {_status, conn} = send_sse(conn, %{
          stage: :deployed,
          event: "stream complete ... instance deployed",
          mac: state.mac,
          timestamp: DateTime.utc_now()
        })

        unsubscribe_all(state.all_topics)
        conn

      {:provision_event, payload} ->
        stage = detect_live_stage(payload)

        {status, conn} =
          if stage && stage != state.last_stage do
            send_sse(conn, %{stage: stage, event: "stage_transition", timestamp: payload.timestamp})
          else
            {:ok, conn}
          end

        if status == :error do
          unsubscribe_all(state.all_topics)
          conn
        else
          {status, conn} = send_sse(conn, payload)

          if status == :error do
            unsubscribe_all(state.all_topics)
            conn
          else
            stream_loop(conn, %{state | last_stage: stage || state.last_stage, keepalive_count: 0})
          end
        end

      {:DOWN, _ref, :process, _pid, reason} ->
        # PubSub crashed ... subscriptions are gone, no point staying alive
        {_status, conn} = send_sse(conn, %{
          stage: :error,
          event: "stream terminated ... PubSub process died (#{inspect(reason)})",
          mac: state.mac,
          timestamp: DateTime.utc_now()
        })

        # topics are already dead (PubSub crashed), but clean up anyway
        unsubscribe_all(state.all_topics)
        conn

      {:plug_conn, :sent} ->
        stream_loop(conn, state)

      other ->
        Logger.debug("Stream #{state.mac} ignoring: #{inspect(other)}")
        stream_loop(conn, state)
    after
      # keepalive every 30s so proxies don't kill the connection
      30_000 ->
        new_count = state.keepalive_count + 1

        if new_count >= @max_keepalives do
          Logger.info("Stream #{state.mac} closing after #{new_count} keepalives (max TTL reached)")

          {_status, conn} = send_sse(conn, %{
            stage: :timeout,
            event: "stream closed ... max idle time exceeded (#{new_count * 30}s)",
            mac: state.mac,
            timestamp: DateTime.utc_now()
          })

          unsubscribe_all(state.all_topics)
          conn
        else
          {status, conn} = send_sse(conn, %{event: "keepalive", timestamp: DateTime.utc_now()})

          if status == :error do
            Logger.debug("Stream #{state.mac} closed ... client disconnected (keepalive write failed)")
            unsubscribe_all(state.all_topics)
            conn
          else
            stream_loop(conn, %{state | keepalive_count: new_count})
          end
        end
    end
  rescue
    e ->
      Logger.debug("Stream #{state.mac} closed: #{Exception.message(e)}")
      unsubscribe_all(state.all_topics)
      conn
  end

  # -- stage detection for replayed history entries --

  defp detect_stage(%{subsystem: :dhcp, event: event}) do
    case event do
      :ack_sent          -> :pxe_handshake_complete
      :discover_received -> :waiting_for_pxe
      _                  -> nil
    end
  end

  defp detect_stage(%{subsystem: :tftp}) do
    :tftp_boot
  end

  defp detect_stage(%{subsystem: :http, event: event}) when is_binary(event) do
    classify_http_path(event)
  end

  defp detect_stage(_), do: nil

  # -- stage detection for live PubSub events --

  defp detect_live_stage(%{subsystem: :dhcp, event: event}) do
    case event do
      :ack_sent          -> :pxe_handshake_complete
      :discover_received -> :waiting_for_pxe
      _                  -> nil
    end
  end

  defp detect_live_stage(%{subsystem: :tftp}) do
    :tftp_boot
  end

  defp detect_live_stage(%{subsystem: :http, event: event}) when is_binary(event) do
    classify_http_path(event)
  end

  defp detect_live_stage(_), do: nil

  # -- shared HTTP path → stage mapping --

  defp classify_http_path(event) do
    cond do
      String.contains?(event, "/boot/ipxe")        -> :ipxe_chain
      String.contains?(event, "/boot/config")       -> :ipxe_chain
      String.contains?(event, "/boot/userdata")     -> :cloud_init
      String.contains?(event, "/meta-data")         -> :cloud_init
      String.contains?(event, "/vendor-data")       -> :cloud_init
      String.contains?(event, "/network-config")    -> :cloud_init
      String.contains?(event, "/boot/provisioned")  -> :provisioned
      String.contains?(event, "/boot/deployed")     -> :deployed
      true                                           -> nil
    end
  end

  # -- SSE encoding --

  @doc false
  defp send_sse(conn, data) do
    json = Jason.encode!(data)
    case chunk(conn, "data: #{json}\n\n") do
      {:ok, conn} -> {:ok, conn}
      {:error, reason} ->
        Logger.debug("SSE chunk write failed: #{inspect(reason)}")
        {:error, conn}
    end
  end

  # -- PubSub cleanup --

  defp unsubscribe_all(topics) do
    Enum.each(topics, fn topic ->
      Phoenix.PubSub.unsubscribe(Metadata.PubSub, topic)
    end)
  rescue
    # PubSub may already be down
    _ -> :ok
  end

  # -- TFTP topic subscription --

  defp subscribe_tftp_topics(formatted_mac) do
    ips =
      Metadata.History.find(Metadata.DHCP.History, fn e ->
        e.client_mac == formatted_mac
      end)
      |> Enum.map(&Map.get(&1, :client_ip))
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    Enum.each(ips, fn ip ->
      Phoenix.PubSub.subscribe(Metadata.PubSub, "provision:tftp:#{ip}")
    end)

    Enum.map(ips, &"provision:tftp:#{&1}")
  end
end
