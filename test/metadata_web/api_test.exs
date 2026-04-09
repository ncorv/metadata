defmodule MetadataWeb.ApiTest do
  use MetadataWeb.ConnCase, async: true

  @mac "525400392ba8"

  defp post_json(conn, path, body) do
    conn
    |> put_req_header("content-type", "application/json")
    |> post(path, Jason.encode!(body))
  end

  defp put_json(conn, path, body) do
    conn
    |> put_req_header("content-type", "application/json")
    |> put(path, Jason.encode!(body))
  end

  defp create_config!(conn) do
    resp =
      post_json(conn, "/api/configs", %{
        "config" => %{
          "mac" => "52:54:00:39:2b:a8",
          "hostname" => "testvm",
          "timezone" => "UTC"
        },
        "instance" => %{
          "distro" => "ubuntu",
          "image_url" => "https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img"
        }
      })

    assert resp.status == 201
    Jason.decode!(resp.resp_body)["data"]
  end

  describe "POST /api/configs" do
    test "creates config with instance", %{conn: conn} do
      data = create_config!(conn)
      assert data["mac"] == @mac
      assert data["hostname"] == "testvm"
      assert data["instance"]["distro"] == "ubuntu"
      assert data["instance"]["status"] == "created"
    end

    test "creates config without instance", %{conn: conn} do
      resp =
        post_json(conn, "/api/configs", %{
          "config" => %{"mac" => "aa:bb:cc:dd:ee:ff", "hostname" => "bare"}
        })

      assert resp.status == 201
      data = Jason.decode!(resp.resp_body)["data"]
      assert data["hostname"] == "bare"
      assert data["instance"] == nil
    end

    test "rejects invalid mac", %{conn: conn} do
      resp = post_json(conn, "/api/configs", %{"config" => %{"mac" => "not-a-mac"}})
      assert resp.status == 422
    end

    test "rejects invalid distro", %{conn: conn} do
      resp =
        post_json(conn, "/api/configs", %{
          "config" => %{"mac" => "aabbccddeeff"},
          "instance" => %{"distro" => "windows", "image_url" => "https://example.com/img"}
        })

      assert resp.status == 422
    end

    test "rejects missing envelope", %{conn: conn} do
      resp = post_json(conn, "/api/configs", %{"wrong" => %{}})
      assert resp.status == 400
    end
  end

  describe "GET /api/configs/:mac" do
    test "returns config by mac", %{conn: conn} do
      create_config!(conn)
      resp = get(conn, "/api/configs/#{@mac}")
      assert resp.status == 200
      data = Jason.decode!(resp.resp_body)["data"]
      assert data["mac"] == @mac
    end

    test "accepts mac with colons", %{conn: conn} do
      create_config!(conn)
      resp = get(conn, "/api/configs/52:54:00:39:2b:a8")
      assert resp.status == 200
    end

    test "returns 404 for unknown mac", %{conn: conn} do
      resp = get(conn, "/api/configs/000000000000")
      assert resp.status == 404
    end
  end

  describe "GET /api/configs" do
    test "lists all configs", %{conn: conn} do
      create_config!(conn)
      resp = get(conn, "/api/configs")
      assert resp.status == 200
      data = Jason.decode!(resp.resp_body)["data"]
      assert is_list(data)
      assert length(data) >= 1
    end
  end

  describe "PUT /api/configs/:mac" do
    test "updates config fields", %{conn: conn} do
      create_config!(conn)

      resp =
        put_json(conn, "/api/configs/#{@mac}", %{
          "config" => %{"hostname" => "updated"}
        })

      assert resp.status == 200
      data = Jason.decode!(resp.resp_body)["data"]
      assert data["hostname"] == "updated"
    end

    test "returns 404 for unknown mac", %{conn: conn} do
      resp = put_json(conn, "/api/configs/000000000000", %{"config" => %{"hostname" => "x"}})
      assert resp.status == 404
    end
  end

  describe "DELETE /api/configs/:mac" do
    test "deletes config and cascades", %{conn: conn} do
      create_config!(conn)
      resp = delete(conn, "/api/configs/#{@mac}")
      assert resp.status == 204

      resp = get(conn, "/api/configs/#{@mac}")
      assert resp.status == 404

      resp = get(conn, "/api/instances/#{@mac}")
      assert resp.status == 404
    end
  end

  describe "instance endpoints" do
    test "GET /api/instances lists instances", %{conn: conn} do
      create_config!(conn)
      resp = get(conn, "/api/instances")
      assert resp.status == 200
      data = Jason.decode!(resp.resp_body)["data"]
      assert length(data) >= 1
    end

    test "GET /api/instances/:mac returns instance", %{conn: conn} do
      create_config!(conn)
      resp = get(conn, "/api/instances/#{@mac}")
      assert resp.status == 200
      data = Jason.decode!(resp.resp_body)["data"]
      assert data["distro"] == "ubuntu"
    end

    test "PUT /api/instances/:mac updates instance", %{conn: conn} do
      create_config!(conn)

      resp =
        put_json(conn, "/api/instances/#{@mac}", %{
          "instance" => %{"distro" => "debian", "image_url" => "https://cloud.debian.org/img.qcow2"}
        })

      assert resp.status == 200
      data = Jason.decode!(resp.resp_body)["data"]
      assert data["distro"] == "debian"
    end

    test "DELETE /api/instances/:mac removes instance", %{conn: conn} do
      create_config!(conn)
      resp = delete(conn, "/api/instances/#{@mac}")
      assert resp.status == 204

      resp = get(conn, "/api/instances/#{@mac}")
      assert resp.status == 404
    end
  end

  describe "cloud-init endpoints" do
    test "GET /configs/:mac/meta-data returns instance-id and hostname", %{conn: conn} do
      create_config!(conn)
      resp = get(conn, "/configs/#{@mac}/meta-data")
      assert resp.status == 200
      body = resp.resp_body
      assert body =~ "instance-id: #{@mac}"
      assert body =~ "hostname: testvm"
    end

    test "GET /configs/:mac/vendor-data returns empty", %{conn: conn} do
      resp = get(conn, "/configs/#{@mac}/vendor-data")
      assert resp.status == 200
      assert resp.resp_body == ""
    end

    test "GET /configs/:mac/network-config returns dhcp v2 config", %{conn: conn} do
      resp = get(conn, "/configs/#{@mac}/network-config")
      assert resp.status == 200
      assert resp.resp_body =~ "version: 2"
      assert resp.resp_body =~ "dhcp4: true"
    end

    test "GET /boot/userdata returns cloud-config yaml", %{conn: conn} do
      create_config!(conn)
      resp = get(conn, "/boot/userdata?mac=#{@mac}")
      assert resp.status == 200
      assert resp.resp_body =~ "#cloud-config"
      assert resp.resp_body =~ "hostname: testvm"
    end
  end

  describe "boot endpoints" do
    test "GET /boot/config returns distro, image_url, hostname", %{conn: conn} do
      create_config!(conn)
      resp = get(conn, "/boot/config?mac=#{@mac}")
      assert resp.status == 200
      data = Jason.decode!(resp.resp_body)
      assert data["distro"] == "ubuntu"
      assert data["image_url"] =~ "ubuntu"
      assert data["hostname"] == "testvm"
    end

    test "POST /boot/provisioned marks instance", %{conn: conn} do
      create_config!(conn)
      resp = post(conn, "/boot/provisioned?mac=#{@mac}")
      assert resp.status == 200
      data = Jason.decode!(resp.resp_body)
      assert data["status"] == "provisioned"
    end

    test "POST /boot/deployed marks instance as deployed", %{conn: conn} do
      create_config!(conn)
      post(conn, "/boot/provisioned?mac=#{@mac}")
      resp = post(conn, "/boot/deployed?mac=#{@mac}")
      assert resp.status == 200
      data = Jason.decode!(resp.resp_body)
      assert data["status"] == "deployed"
    end

    test "POST /boot/deployed returns 404 for unknown mac", %{conn: conn} do
      resp = post(conn, "/boot/deployed?mac=000000000000")
      assert resp.status == 404
    end

    test "POST /boot/deployed returns 400 without mac", %{conn: conn} do
      resp = post(conn, "/boot/deployed")
      assert resp.status == 400
    end
  end

  describe "cloud-init deployed callback in runcmd" do
    test "runcmd always includes deployed callback curl even without user runcmd", %{conn: conn} do
      create_config!(conn)
      resp = get(conn, "/boot/userdata?mac=#{@mac}")
      output = resp.resp_body
      assert output =~ "runcmd:"
      assert output =~ "/boot/deployed?mac=#{@mac}"
    end

    test "runcmd appends deployed callback after user commands", %{conn: conn} do
      create_config!(conn)

      {:ok, _} = Metadata.Configs.update_config(
        Metadata.Configs.get_config(@mac),
        %{"runcmd" => ["echo hello", "echo world"]}
      )

      resp = get(conn, "/boot/userdata?mac=#{@mac}")
      output = resp.resp_body
      assert output =~ "  - echo hello"
      assert output =~ "  - echo world"
      assert output =~ "curl -s -X POST"
      assert output =~ "/boot/deployed?mac=#{@mac}"
    end
  end

  describe "POST /boot/reset" do
    test "resets deployed instance back to created", %{conn: conn} do
      create_config!(conn)
      post(conn, "/boot/provisioned?mac=#{@mac}")
      post(conn, "/boot/deployed?mac=#{@mac}")

      resp = post(conn, "/boot/reset?mac=#{@mac}")
      assert resp.status == 200
      data = Jason.decode!(resp.resp_body)
      assert data["status"] == "created"

      instance = Metadata.Instances.get_instance(@mac)
      assert instance.status == "created"
    end

    test "returns 404 for unknown mac", %{conn: conn} do
      resp = post(conn, "/boot/reset?mac=000000000000")
      assert resp.status == 404
    end

    test "returns 400 without mac", %{conn: conn} do
      resp = post(conn, "/boot/reset")
      assert resp.status == 400
    end

    test "flushes DHCP history for the MAC", %{conn: conn} do
      create_config!(conn)

      Metadata.History.record(Metadata.DHCP.History, %{
        client_mac: "52:54:00:39:2B:A8",
        client_arch: :efi_x64,
        boot_file: "ipxe.efi",
        xid: 11111,
        final_state: :ack_sent,
        elapsed_ms: 42,
        events: [{:init, 0}, {:ack_sent, 42}]
      })

      _ = Metadata.History.count(Metadata.DHCP.History)

      before = Metadata.History.find(Metadata.DHCP.History, fn e ->
        e.client_mac == "52:54:00:39:2B:A8"
      end)
      assert length(before) >= 1

      post(conn, "/boot/reset?mac=#{@mac}")

      _ = Metadata.History.count(Metadata.DHCP.History)

      after_reset = Metadata.History.find(Metadata.DHCP.History, fn e ->
        e.client_mac == "52:54:00:39:2B:A8"
      end)
      assert after_reset == []
    end

    test "flushes HTTP history for the MAC", %{conn: conn} do
      create_config!(conn)

      get(conn, "/boot/config?mac=#{@mac}")
      get(conn, "/boot/userdata?mac=#{@mac}")

      _ = Metadata.History.count(Metadata.HTTP.History)

      before = Metadata.History.find(Metadata.HTTP.History, fn e ->
        String.contains?(e.query || "", "mac=#{@mac}")
      end)
      assert length(before) >= 2

      post(conn, "/boot/reset?mac=#{@mac}")

      _ = Metadata.History.count(Metadata.HTTP.History)

      after_reset = Metadata.History.find(Metadata.HTTP.History, fn e ->
        String.contains?(e.query || "", "mac=#{@mac}") and e.path != "/boot/reset"
      end)
      assert after_reset == []
    end

    test "kills active provision tracker for the MAC", %{conn: conn} do
      create_config!(conn)

      {:ok, pid} = Metadata.Provision.Tracker.ensure_started(@mac)
      assert Process.alive?(pid)

      post(conn, "/boot/reset?mac=#{@mac}")

      Process.sleep(50)
      refute Process.alive?(pid)
    end

    test "trace returns only the reset request itself after reset", %{conn: conn} do
      create_config!(conn)

      Metadata.History.record(Metadata.DHCP.History, %{
        client_mac: "52:54:00:39:2B:A8",
        client_arch: :efi_x64,
        boot_file: "ipxe.efi",
        xid: 22222,
        final_state: :ack_sent,
        elapsed_ms: 50,
        events: [{:init, 0}, {:ack_sent, 50}]
      })

      get(conn, "/boot/config?mac=#{@mac}")

      _ = Metadata.History.count(Metadata.DHCP.History)
      _ = Metadata.History.count(Metadata.HTTP.History)

      before = Metadata.Provision.trace(@mac)
      assert before.records > 0

      post(conn, "/boot/reset?mac=#{@mac}")

      _ = Metadata.History.count(Metadata.DHCP.History)
      _ = Metadata.History.count(Metadata.HTTP.History)

      after_reset = Metadata.Provision.trace(@mac)
      assert after_reset.records == 1
      [entry] = after_reset.timeline
      assert entry.subsystem == :http
      assert entry.event =~ "/boot/reset"
    end

    test "resets provision_stage to nil", %{conn: conn} do
      create_config!(conn)

      post_json(conn, "/boot/progress?mac=#{@mac}", %{"stage" => "modloop_loaded"})
      post_json(conn, "/boot/progress?mac=#{@mac}", %{"stage" => "drivers_loaded"})

      instance = Metadata.Instances.get_instance(@mac)
      assert instance.provision_stage == "drivers_loaded"

      post(conn, "/boot/reset?mac=#{@mac}")

      instance = Metadata.Instances.get_instance(@mac)
      assert instance.provision_stage == nil
    end
  end

  describe "POST /boot/progress" do
    test "advances provision_stage forward", %{conn: conn} do
      create_config!(conn)

      resp = post_json(conn, "/boot/progress?mac=#{@mac}", %{"stage" => "modloop_loaded"})
      assert resp.status == 200
      data = Jason.decode!(resp.resp_body)
      assert data["provision_stage"] == "modloop_loaded"

      resp = post_json(conn, "/boot/progress?mac=#{@mac}", %{"stage" => "drivers_loaded"})
      assert resp.status == 200
      data = Jason.decode!(resp.resp_body)
      assert data["provision_stage"] == "drivers_loaded"
    end

    test "accepts any stage value ... script owns this column", %{conn: conn} do
      create_config!(conn)

      resp = post_json(conn, "/boot/progress?mac=#{@mac}", %{"stage" => "custom_thing"})
      assert resp.status == 200
      data = Jason.decode!(resp.resp_body)
      assert data["provision_stage"] == "custom_thing"
    end

    test "overwrites earlier stage without complaint", %{conn: conn} do
      create_config!(conn)

      post_json(conn, "/boot/progress?mac=#{@mac}", %{"stage" => "image_downloaded"})

      resp = post_json(conn, "/boot/progress?mac=#{@mac}", %{"stage" => "modloop_loaded"})
      assert resp.status == 200
      data = Jason.decode!(resp.resp_body)
      assert data["provision_stage"] == "modloop_loaded"
    end

    test "duplicate stage is a no-op overwrite", %{conn: conn} do
      create_config!(conn)

      post_json(conn, "/boot/progress?mac=#{@mac}", %{"stage" => "config_fetched"})

      resp = post_json(conn, "/boot/progress?mac=#{@mac}", %{"stage" => "config_fetched"})
      assert resp.status == 200
      data = Jason.decode!(resp.resp_body)
      assert data["provision_stage"] == "config_fetched"
    end

    test "returns 404 for unknown mac", %{conn: conn} do
      resp = post_json(conn, "/boot/progress?mac=000000000000", %{"stage" => "modloop_loaded"})
      assert resp.status == 404
    end

    test "returns 400 without mac", %{conn: conn} do
      resp = post_json(conn, "/boot/progress", %{"stage" => "modloop_loaded"})
      assert resp.status == 400
    end

    test "returns 400 without stage in body", %{conn: conn} do
      create_config!(conn)

      resp = post_json(conn, "/boot/progress?mac=#{@mac}", %{})
      assert resp.status == 400
      data = Jason.decode!(resp.resp_body)
      assert data["error"] =~ "stage"
    end

    test "walks through all stages in order", %{conn: conn} do
      create_config!(conn)

      stages = Metadata.Models.Instance.provision_stages()

      for stage <- stages do
        resp = post_json(conn, "/boot/progress?mac=#{@mac}", %{"stage" => stage})
        assert resp.status == 200
        data = Jason.decode!(resp.resp_body)
        assert data["provision_stage"] == stage
      end

      instance = Metadata.Instances.get_instance(@mac)
      assert instance.provision_stage == "script_complete"
    end

    test "broadcasts progress event on PubSub", %{conn: conn} do
      create_config!(conn)
      normalized = Metadata.Net.normalize_mac(@mac)
      topic = "provision:#{normalized}"
      Phoenix.PubSub.subscribe(Metadata.PubSub, topic)

      post_json(conn, "/boot/progress?mac=#{@mac}", %{"stage" => "disk_identified"})

      assert_receive {:provision_event, %{subsystem: :script, event: "disk_identified"}}, 1000

      Phoenix.PubSub.unsubscribe(Metadata.PubSub, topic)
    end

    test "provision_stage visible in instance GET", %{conn: conn} do
      create_config!(conn)

      post_json(conn, "/boot/progress?mac=#{@mac}", %{"stage" => "image_written"})

      resp = get(conn, "/api/instances/#{@mac}")
      assert resp.status == 200
      data = Jason.decode!(resp.resp_body)
      assert data["data"]["provision_stage"] == "image_written"
    end
  end
end
