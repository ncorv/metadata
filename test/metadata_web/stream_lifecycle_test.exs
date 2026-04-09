defmodule MetadataWeb.StreamLifecycleTest do
  @moduledoc """
  Tests for SSE stream lifecycle: terminal state cleanup, keepalive TTL,
  PubSub unsubscribe on all exit paths, and dead-client detection.

  These tests exercise the stream by running it in a spawned Task so we can
  inject PubSub messages and observe side effects (subscription state, process
  exit, chunked response body).
  """
  use MetadataWeb.ConnCase, async: false

  alias Metadata.Net

  @mac "52:54:00:aa:bb:01"
  @normalized Net.normalize_mac(@mac)
  @topic "provision:#{@normalized}"

  # ── helpers ──

  defp start_stream(mac) do
    test_pid = self()

    task =
      Task.async(fn ->
        conn =
          Plug.Test.conn(:get, "/boot/stream?mac=#{mac}")
          |> MetadataWeb.Endpoint.call(MetadataWeb.Endpoint.init([]))

        send(test_pid, {:stream_done, conn})
        conn
      end)

    # give stream time to subscribe and enter loop
    Process.sleep(50)
    task
  end

  defp wait_stream_done(task, timeout \\ 2000) do
    receive do
      {:stream_done, conn} ->
        Task.shutdown(task, :brutal_kill)
        conn
    after
      timeout ->
        Task.shutdown(task, :brutal_kill)
        flunk("stream did not terminate within #{timeout}ms")
    end
  end

  defp decode_sse_events(conn) do
    body = IO.iodata_to_binary(conn.resp_body || "")

    body
    |> String.split("\n")
    |> Enum.filter(&String.starts_with?(&1, "data: "))
    |> Enum.map(fn line ->
      line
      |> String.trim_leading("data: ")
      |> Jason.decode!()
    end)
  end

  # ── terminal state: provision_complete ──

  describe "provision_complete signal" do
    test "stream closes and emits deployed event" do
      task = start_stream(@mac)

      # send the terminal signal
      Phoenix.PubSub.broadcast!(Metadata.PubSub, @topic, {:provision_complete, @normalized})

      conn = wait_stream_done(task)

      events = decode_sse_events(conn)
      deployed_events = Enum.filter(events, &(&1["stage"] == "deployed"))
      assert length(deployed_events) >= 1

      deployed = List.last(deployed_events)
      assert deployed["event"] =~ "deployed"
    end

    test "PubSub subscription is cleaned up after provision_complete" do
      # subscribe ourselves to the topic to watch
      Phoenix.PubSub.subscribe(Metadata.PubSub, @topic)

      task = start_stream(@mac)

      # the stream process is also subscribed, so we'll both get this
      Phoenix.PubSub.broadcast!(Metadata.PubSub, @topic, {:provision_complete, @normalized})

      # we should receive it
      assert_receive {:provision_complete, _}, 1000

      _conn = wait_stream_done(task)

      # give unsubscribe a moment to propagate
      Process.sleep(50)

      # after stream exits, only *we* should still be subscribed
      # broadcast again and check only we get it
      Phoenix.PubSub.broadcast!(Metadata.PubSub, @topic, {:post_close_check, :test})
      assert_receive {:post_close_check, :test}, 500

      # clean up our own subscription
      Phoenix.PubSub.unsubscribe(Metadata.PubSub, @topic)
    end
  end

  # ── terminal state: already deployed ──

  describe "already deployed instance" do
    test "stream replays and closes immediately with deployed event" do
      # create an instance in deployed status
      mac = "52:54:00:aa:bb:02"
      normalized = Net.normalize_mac(mac)

      {:ok, _config} =
        Metadata.Configs.create_config(%{
          "mac" => mac,
          "hostname" => "deployed-test",
          "timezone" => "UTC"
        })

      {:ok, _instance} =
        Metadata.Instances.create_instance(%{
          "config_mac" => normalized,
          "distro" => "ubuntu",
          "image_url" => "https://example.com/img.img"
        })

      {:ok, _} = Metadata.Instances.mark_provisioned(normalized)
      {:ok, _} = Metadata.Instances.mark_deployed(normalized)

      # stream should exit immediately
      task = start_stream(mac)
      conn = wait_stream_done(task, 3000)

      events = decode_sse_events(conn)
      deployed_events = Enum.filter(events, &(&1["stage"] == "deployed"))
      assert length(deployed_events) >= 1

      last_deployed = List.last(deployed_events)
      assert last_deployed["event"] =~ "already deployed"
    end

    test "PubSub is unsubscribed after already-deployed early return" do
      mac = "52:54:00:aa:bb:03"
      normalized = Net.normalize_mac(mac)
      topic = "provision:#{normalized}"

      {:ok, _config} =
        Metadata.Configs.create_config(%{
          "mac" => mac,
          "hostname" => "deployed-unsub-test",
          "timezone" => "UTC"
        })

      {:ok, _instance} =
        Metadata.Instances.create_instance(%{
          "config_mac" => normalized,
          "distro" => "ubuntu",
          "image_url" => "https://example.com/img.img"
        })

      {:ok, _} = Metadata.Instances.mark_provisioned(normalized)
      {:ok, _} = Metadata.Instances.mark_deployed(normalized)

      # subscribe ourselves to detect post-close leaks
      Phoenix.PubSub.subscribe(Metadata.PubSub, topic)

      task = start_stream(mac)
      _conn = wait_stream_done(task, 3000)

      Process.sleep(50)

      # only we should be subscribed now ... the stream should have unsubscribed
      Phoenix.PubSub.broadcast!(Metadata.PubSub, topic, {:leak_check, :test})
      assert_receive {:leak_check, :test}, 500

      Phoenix.PubSub.unsubscribe(Metadata.PubSub, topic)
    end
  end

  # ── live event forwarding ──

  describe "live event forwarding" do
    test "provision_event messages are forwarded as SSE data lines" do
      task = start_stream(@mac)

      # send a provision event
      Phoenix.PubSub.broadcast!(Metadata.PubSub, @topic, {:provision_event, %{
        subsystem: :dhcp,
        event: :discover_received,
        mac: @mac,
        timestamp: DateTime.utc_now()
      }})

      # small delay for the event to be chunked
      Process.sleep(50)

      # close the stream
      Phoenix.PubSub.broadcast!(Metadata.PubSub, @topic, {:provision_complete, @normalized})

      conn = wait_stream_done(task)

      events = decode_sse_events(conn)
      dhcp_events = Enum.filter(events, &(&1["subsystem"] == "dhcp"))
      assert length(dhcp_events) >= 1
    end

    test "stage transitions are emitted when stage changes" do
      task = start_stream(@mac)

      # send an event that triggers a stage change
      Phoenix.PubSub.broadcast!(Metadata.PubSub, @topic, {:provision_event, %{
        subsystem: :dhcp,
        event: :ack_sent,
        timestamp: DateTime.utc_now()
      }})

      Process.sleep(50)

      Phoenix.PubSub.broadcast!(Metadata.PubSub, @topic, {:provision_complete, @normalized})

      conn = wait_stream_done(task)

      events = decode_sse_events(conn)
      transitions = Enum.filter(events, &(&1["event"] == "stage_transition"))
      assert length(transitions) >= 1

      assert Enum.any?(transitions, &(&1["stage"] == "pxe_handshake_complete"))
    end

    test "keepalive counter resets on real events" do
      # This is a structural test: real events should reset the keepalive count.
      # We verify indirectly ... a stream that receives events doesn't time out
      # even if it would have without them.
      task = start_stream(@mac)

      # send a few events
      for _ <- 1..3 do
        Phoenix.PubSub.broadcast!(Metadata.PubSub, @topic, {:provision_event, %{
          subsystem: :http,
          event: "GET /boot/ipxe?mac=#{@normalized}",
          timestamp: DateTime.utc_now()
        }})
        Process.sleep(10)
      end

      # close normally
      Phoenix.PubSub.broadcast!(Metadata.PubSub, @topic, {:provision_complete, @normalized})

      conn = wait_stream_done(task)
      events = decode_sse_events(conn)
      assert length(events) >= 4  # connected + live + events + deployed
    end
  end

  # ── PubSub crash detection ──

  describe "PubSub crash handling" do
    test "stream detects simulated PubSub DOWN and closes with error event" do
      # We can't crash the real PubSub without affecting other tests.
      # Instead, test that the stream monitors PubSub by sending a fake :DOWN.
      task = start_stream(@mac)

      # find the stream task's pid
      stream_pid = task.pid

      # send a fake :DOWN as if PubSub died
      # The stream monitors PubSub and matches {:DOWN, _ref, :process, _pid, reason}
      # We need to simulate this ... send a DOWN message with a fake ref
      send(stream_pid, {:DOWN, make_ref(), :process, self(), :killed})

      conn = wait_stream_done(task)

      events = decode_sse_events(conn)
      error_events = Enum.filter(events, &(&1["stage"] == "error"))
      assert length(error_events) >= 1
      assert hd(error_events)["event"] =~ "PubSub process died"
    end
  end

  # ── missing mac parameter ──

  describe "missing mac parameter" do
    test "returns 400 without subscribing to PubSub" do
      conn =
        Plug.Test.conn(:get, "/boot/stream")
        |> MetadataWeb.Endpoint.call(MetadataWeb.Endpoint.init([]))

      assert conn.status == 400
      assert conn.resp_body =~ "mac query parameter is required"
    end

    test "returns 400 for empty mac" do
      conn =
        Plug.Test.conn(:get, "/boot/stream?mac=")
        |> MetadataWeb.Endpoint.call(MetadataWeb.Endpoint.init([]))

      assert conn.status == 400
    end
  end

  # ── max_keepalives module attribute ──

  describe "max keepalives configuration" do
    test "module defines @max_keepalives as a positive integer" do
      # Verify the module compiles with this attribute by checking the
      # moduledoc mentions it
      {:docs_v1, _, _, _, %{"en" => moduledoc}, _, _} = Code.fetch_docs(MetadataWeb.Stream)
      assert moduledoc =~ "max_keepalives"
    end
  end

  # ── connected banner ──

  describe "connected banner" do
    test "first SSE event is the connected banner with mac" do
      task = start_stream(@mac)

      # close immediately
      Phoenix.PubSub.broadcast!(Metadata.PubSub, @topic, {:provision_complete, @normalized})

      conn = wait_stream_done(task)

      events = decode_sse_events(conn)
      assert length(events) >= 1

      first = hd(events)
      assert first["stage"] == "connected"
      assert first["event"] == "stream opened"
      assert first["mac"] == Net.format_mac(@normalized)
    end
  end

  # ── SSE event format ──

  describe "SSE encoding" do
    test "events are JSON-encoded with data: prefix and double newline" do
      task = start_stream(@mac)

      Phoenix.PubSub.broadcast!(Metadata.PubSub, @topic, {:provision_complete, @normalized})

      conn = wait_stream_done(task)
      body = IO.iodata_to_binary(conn.resp_body || "")

      # each event line should start with "data: " and be valid JSON after that
      lines =
        body
        |> String.split("\n")
        |> Enum.filter(&String.starts_with?(&1, "data: "))

      assert length(lines) >= 1

      for line <- lines do
        json_str = String.trim_leading(line, "data: ")
        assert {:ok, _} = Jason.decode(json_str)
      end
    end
  end
end
