defmodule MetadataWeb.GateControllerTest do
  use MetadataWeb.ConnCase, async: false

  alias Metadata.Repo
  alias Metadata.Models.{Config, Instance}

  @raw_mac "52:54:00:39:2b:a8"

  defp create_instance! do
    {:ok, config} =
      %Config{}
      |> Config.changeset(%{mac: @raw_mac, hostname: "gatevm", timezone: "UTC"})
      |> Repo.insert()

    {:ok, instance} =
      %Instance{}
      |> Instance.changeset(%{
        config_mac: config.mac,
        distro: "ubuntu",
        image_url: "https://example.com/image.img"
      })
      |> Repo.insert()

    instance
  end

  setup do
    # Clean up any existing tracker for our MAC between tests
    normalized = Metadata.Net.normalize_mac(@raw_mac)
    try do
      Metadata.Provision.Tracker.resume(normalized)
    rescue
      _ -> :ok
    catch
      _, _ -> :ok
    end
    :ok
  end

  describe "GET /boot/gate" do
    test "returns proceed when no gate held", %{conn: conn} do
      create_instance!()
      Metadata.Provision.Tracker.ensure_started(@raw_mac)
      # Make sure gate is open
      normalized = Metadata.Net.normalize_mac(@raw_mac)
      Metadata.Provision.Tracker.resume(normalized)

      conn = get(conn, "/boot/gate?mac=#{@raw_mac}&stage=cloud_init")
      assert %{"action" => "proceed"} = json_response(conn, 200)
    end

    test "returns 400 when mac missing", %{conn: conn} do
      conn = get(conn, "/boot/gate?stage=cloud_init")
      assert %{"error" => _} = json_response(conn, 400)
    end

    test "returns 400 when stage missing", %{conn: conn} do
      conn = get(conn, "/boot/gate?mac=#{@raw_mac}")
      assert %{"error" => _} = json_response(conn, 400)
    end
  end

  describe "POST /boot/hold" do
    test "holds gate for a mac", %{conn: conn} do
      create_instance!()
      Metadata.Provision.Tracker.ensure_started(@raw_mac)

      conn = post(conn, "/boot/hold?mac=#{@raw_mac}", %{})
      assert %{"status" => "held"} = json_response(conn, 200)

      # Verify gate is now held
      conn2 = build_conn()
      conn2 = get(conn2, "/boot/gate?mac=#{@raw_mac}&stage=cloud_init")
      assert %{"action" => "hold"} = json_response(conn2, 200)
    end

    test "returns 400 when mac missing", %{conn: conn} do
      conn = post(conn, "/boot/hold", %{})
      assert %{"error" => _} = json_response(conn, 400)
    end

    test "holds with reason and stage", %{conn: conn} do
      create_instance!()
      Metadata.Provision.Tracker.ensure_started(@raw_mac)

      conn = post(conn, "/boot/hold?mac=#{@raw_mac}", %{reason: "manual inspection", stage: "cloud_init"})
      assert %{"status" => "held"} = json_response(conn, 200)
    end
  end

  describe "POST /boot/resume" do
    test "resumes gate for a mac", %{conn: conn} do
      create_instance!()
      Metadata.Provision.Tracker.ensure_started(@raw_mac)

      # Hold first
      post(conn, "/boot/hold?mac=#{@raw_mac}", %{})

      # Then resume
      conn2 = build_conn()
      conn2 = post(conn2, "/boot/resume?mac=#{@raw_mac}")
      assert %{"status" => "open"} = json_response(conn2, 200)

      # Verify gate is now open
      conn3 = build_conn()
      conn3 = get(conn3, "/boot/gate?mac=#{@raw_mac}&stage=cloud_init")
      assert %{"action" => "proceed"} = json_response(conn3, 200)
    end

    test "returns 400 when mac missing", %{conn: conn} do
      conn = post(conn, "/boot/resume")
      assert %{"error" => _} = json_response(conn, 400)
    end
  end
end
