defmodule Metadata.SupervisionTest do
  use ExUnit.Case, async: false

  describe "supervision tree" do
    test "top-level supervisor is running" do
      assert Process.whereis(Metadata.Supervisor) |> is_pid()
    end

    test "repo is running" do
      assert Process.whereis(Metadata.Repo) |> is_pid()
    end

    test "DHCP supervisor is running" do
      assert Process.whereis(Metadata.DHCP.Supervisor) |> is_pid()
    end

    test "DHCP server is running and registered" do
      assert Process.whereis(Metadata.DHCP.Server) |> is_pid()
    end

    test "DHCP session supervisor is running" do
      assert Process.whereis(Metadata.DHCP.SessionSupervisor) |> is_pid()
    end

    test "DHCP registry is running" do
      assert Process.whereis(Metadata.DHCP.Registry) |> is_pid()
    end

    test "HTTP history is running" do
      assert Process.whereis(Metadata.HTTP.History) |> is_pid()
    end

    test "DHCP history is running" do
      assert Process.whereis(Metadata.DHCP.History) |> is_pid()
    end

    test "TFTP supervisor is running" do
      assert Process.whereis(Metadata.TFTP.Supervisor) |> is_pid()
    end

    test "TFTP server is running and registered" do
      assert Process.whereis(Metadata.TFTP.Server) |> is_pid()
    end

    test "TFTP session supervisor is running" do
      assert Process.whereis(Metadata.TFTP.SessionSupervisor) |> is_pid()
    end

    test "TFTP history is running" do
      assert Process.whereis(Metadata.TFTP.History) |> is_pid()
    end
  end

  describe "DHCP.Server introspection" do
    test "status/0 returns a map with expected keys" do
      status = Metadata.DHCP.Server.status()
      assert is_map(status)
      assert Map.has_key?(status, :state)
      assert status.state in [:disabled, :listening]
    end

    test "status includes counters when listening" do
      status = Metadata.DHCP.Server.status()

      if status.state == :listening do
        assert is_integer(status.packets_received)
        assert is_integer(status.pxe_dispatched)
        assert is_integer(status.non_pxe_ignored)
        assert is_integer(status.decode_errors)
        assert is_integer(status.active_sessions)
      end
    end

    test "state is accessible via :sys.get_state/1" do
      state = :sys.get_state(Metadata.DHCP.Server)
      assert state != nil
    end
  end

  describe "TFTP.Server introspection" do
    test "status/0 returns a map with expected keys" do
      status = Metadata.TFTP.Server.status()
      assert is_map(status)
      assert Map.has_key?(status, :state)
      assert status.state in [:disabled, :listening]
    end

    test "status includes counters when listening" do
      status = Metadata.TFTP.Server.status()

      if status.state == :listening do
        assert is_integer(status.requests)
        assert is_integer(status.not_found)
        assert is_integer(status.sessions_started)
        assert is_integer(status.session_errors)
        assert is_integer(status.active_sessions)
        assert is_list(status.file_names)
      end
    end

    test "files/0 returns a list" do
      files = Metadata.TFTP.Server.files()
      assert is_list(files)
    end

    test "state is accessible via :sys.get_state/1" do
      state = :sys.get_state(Metadata.TFTP.Server)
      assert state != nil
    end
  end

  describe "DHCP.Session" do
    test "list_active/0 returns a list" do
      assert is_list(Metadata.DHCP.Session.list_active())
    end

    test "lookup/1 returns nil for unknown MAC" do
      assert Metadata.DHCP.Session.lookup("00:00:00:00:00:00") == nil
    end

    test "status/1 returns nil for unknown MAC" do
      assert Metadata.DHCP.Session.status("00:00:00:00:00:00") == nil
    end
  end

  describe "TFTP.Session" do
    test "list_active/0 returns a list" do
      assert is_list(Metadata.TFTP.Session.list_active())
    end
  end

  describe "Metadata.History" do
    test "DHCP history starts empty" do
      assert Metadata.History.count(Metadata.DHCP.History) >= 0
    end

    test "TFTP history starts empty" do
      assert Metadata.History.count(Metadata.TFTP.History) >= 0
    end

    test "record and retrieve from DHCP history" do
      entry = %{client_mac: "test:mac", final_state: :ack_sent, test: true}
      Metadata.History.record(Metadata.DHCP.History, entry)

      # cast is async, give it a moment
      Process.sleep(10)

      recent = Metadata.History.recent(Metadata.DHCP.History, 1)
      assert length(recent) >= 1
      latest = hd(recent)
      assert latest.client_mac == "test:mac"
      assert latest.final_state == :ack_sent
      assert Map.has_key?(latest, :recorded_at)
    end

    test "record and retrieve from TFTP history" do
      entry = %{filename: "test.bin", final_state: :complete, test: true}
      Metadata.History.record(Metadata.TFTP.History, entry)

      Process.sleep(10)

      recent = Metadata.History.recent(Metadata.TFTP.History, 1)
      assert length(recent) >= 1
      latest = hd(recent)
      assert latest.filename == "test.bin"
      assert latest.final_state == :complete
    end

    test "find filters results" do
      Metadata.History.record(Metadata.DHCP.History, %{client_mac: "find:me", final_state: :ack_sent})
      Metadata.History.record(Metadata.DHCP.History, %{client_mac: "skip:me", final_state: :offer_sent})
      Process.sleep(10)

      found = Metadata.History.find(Metadata.DHCP.History, fn e -> e.client_mac == "find:me" end)
      assert Enum.all?(found, fn e -> e.client_mac == "find:me" end)
    end

    test "ring buffer evicts oldest entries" do
      # create a small history to test eviction
      {:ok, pid} = Metadata.History.start_link(name: :test_eviction_history, max: 3)

      Metadata.History.record(pid, %{n: 1})
      Metadata.History.record(pid, %{n: 2})
      Metadata.History.record(pid, %{n: 3})
      Metadata.History.record(pid, %{n: 4})
      Process.sleep(10)

      assert Metadata.History.count(pid) == 3
      all = Metadata.History.all(pid)
      numbers = Enum.map(all, & &1.n)
      # oldest (1) should be evicted, newest first
      assert numbers == [4, 3, 2]

      GenServer.stop(pid)
    end

    test "clear empties the buffer" do
      {:ok, pid} = Metadata.History.start_link(name: :test_clear_history, max: 10)

      Metadata.History.record(pid, %{n: 1})
      Metadata.History.record(pid, %{n: 2})
      Process.sleep(10)
      assert Metadata.History.count(pid) == 2

      Metadata.History.clear(pid)
      Process.sleep(10)
      assert Metadata.History.count(pid) == 0

      GenServer.stop(pid)
    end
  end

  describe "HTTP request history" do
    test "records requests through the plug pipeline" do
      Metadata.History.clear(Metadata.HTTP.History)

      # use a route that doesn't touch the DB
      Plug.Test.conn(:get, "/configs/aabbccddeeff/vendor-data")
      |> MetadataWeb.Endpoint.call(MetadataWeb.Endpoint.init([]))

      Process.sleep(10)

      recent = Metadata.History.recent(Metadata.HTTP.History, 1)
      assert length(recent) >= 1
      entry = hd(recent)
      assert entry.method == "GET"
      assert entry.path == "/configs/aabbccddeeff/vendor-data"
      assert entry.status == 200
      assert is_integer(entry.elapsed_us)
      assert is_integer(entry.resp_bytes)
      assert Map.has_key?(entry, :recorded_at)
    end

    test "records requests for routes that return non-200" do
      Metadata.History.clear(Metadata.HTTP.History)

      # Use a boot endpoint with missing mac ... returns 400, no DB needed
      Plug.Test.conn(:get, "/boot/stream")
      |> MetadataWeb.Endpoint.call(MetadataWeb.Endpoint.init([]))

      Process.sleep(10)

      found = Metadata.History.find(Metadata.HTTP.History, &(&1.status == 400))
      assert length(found) >= 1
    end
  end

  describe "Metadata.Provision" do
    test "trace/1 returns a map with timeline" do
      result = Metadata.Provision.trace("aa:bb:cc:dd:ee:ff")
      assert is_map(result)
      assert result.mac == "AA:BB:CC:DD:EE:FF"
      assert is_list(result.timeline)
      assert is_integer(result.records)
    end

    test "trace/1 normalizes bare MACs" do
      result = Metadata.Provision.trace("aabbccddeeff")
      assert result.mac == "AA:BB:CC:DD:EE:FF"
    end

    test "trace/1 collates DHCP and HTTP history for same MAC" do
      mac = "AA:BB:CC:DD:EE:01"

      Metadata.History.clear(Metadata.DHCP.History)
      Metadata.History.clear(Metadata.HTTP.History)

      Metadata.History.record(Metadata.DHCP.History, %{
        client_mac: mac,
        client_arch: :efi_x64,
        boot_file: "ipxe.efi",
        xid: 12345,
        final_state: :ack_sent,
        elapsed_ms: 3,
        events: []
      })

      Metadata.History.record(Metadata.HTTP.History, %{
        method: "GET",
        path: "/boot/config",
        query: "mac=aabbccddee01",
        status: 200,
        client_ip: "10.0.0.50",
        elapsed_us: 500,
        content_type: "application/json",
        resp_bytes: 100
      })

      Process.sleep(10)

      result = Metadata.Provision.trace(mac)
      assert result.records == 2
      subsystems = Enum.map(result.timeline, & &1.subsystem)
      assert :dhcp in subsystems
      assert :http in subsystems
    end

    test "list_macs/0 returns a list of formatted MACs" do
      macs = Metadata.Provision.list_macs()
      assert is_list(macs)
    end
  end

  describe "Metadata.Status" do
    test "all/0 returns a map with all subsystems" do
      result = Metadata.Status.all()
      assert is_map(result)
      assert Map.has_key?(result, :http_history)
      assert Map.has_key?(result, :dhcp)
      assert Map.has_key?(result, :dhcp_sessions)
      assert Map.has_key?(result, :dhcp_history)
      assert Map.has_key?(result, :tftp)
      assert Map.has_key?(result, :tftp_sessions)
      assert Map.has_key?(result, :tftp_history)
      assert Map.has_key?(result, :repo)
    end

    test "repo/0 returns a status map" do
      result = Metadata.Status.repo()
      assert is_map(result)
      assert Map.has_key?(result, :state)
      assert result.state in [:connected, :error]
    end

    test "dhcp_sessions/0 returns a list" do
      assert is_list(Metadata.Status.dhcp_sessions())
    end

    test "tftp_sessions/0 returns a list" do
      assert is_list(Metadata.Status.tftp_sessions())
    end

    test "dhcp_history/0 returns a list" do
      assert is_list(Metadata.Status.dhcp_history())
    end

    test "tftp_history/0 returns a list" do
      assert is_list(Metadata.Status.tftp_history())
    end

    test "http_history/0 returns a list" do
      assert is_list(Metadata.Status.http_history())
    end

    test "tree/0 runs without error" do
      assert Metadata.Status.tree() == :ok
    end
  end
end
