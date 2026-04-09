defmodule MetadataWeb.BootControllerTest do
  use MetadataWeb.ConnCase, async: true

  alias Metadata.Repo
  alias Metadata.Models.{Config, Instance}

  @mac "525400392ba8"
  @raw_mac "52:54:00:39:2b:a8"

  defp seed_config_and_instance!(_context \\ %{}) do
    {:ok, config} =
      %Config{}
      |> Config.changeset(%{mac: @raw_mac, hostname: "testvm", timezone: "UTC"})
      |> Repo.insert()

    {:ok, instance} =
      %Instance{}
      |> Instance.changeset(%{
        config_mac: config.mac,
        distro: "ubuntu",
        image_url: "https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img"
      })
      |> Repo.insert()

    {config, instance}
  end

  # ── POST /boot/error ──

  describe "POST /boot/error" do
    test "marks instance as error", %{conn: conn} do
      {_config, _instance} = seed_config_and_instance!()

      resp =
        conn
        |> post("/boot/error?mac=#{@raw_mac}")

      assert json_response(resp, 200) == %{
               "status" => "error",
               "config_mac" => @mac
             }

      # verify DB
      instance = Repo.get_by!(Instance, config_mac: @mac)
      assert instance.status == "error"
    end

    test "preserves provision_stage when marking error", %{conn: conn} do
      {_config, _instance} = seed_config_and_instance!()

      # first set a provision_stage
      Repo.get_by!(Instance, config_mac: @mac)
      |> Ecto.Changeset.change(provision_stage: "image_downloaded")
      |> Repo.update!()

      conn
      |> post("/boot/error?mac=#{@raw_mac}")
      |> json_response(200)

      instance = Repo.get_by!(Instance, config_mac: @mac)
      assert instance.status == "error"
      assert instance.provision_stage == "image_downloaded"
    end

    test "returns 404 for unknown MAC", %{conn: conn} do
      resp =
        conn
        |> post("/boot/error?mac=00:00:00:00:00:01")

      assert json_response(resp, 404)["error"] =~ "no instance"
    end

    test "returns 400 when mac is missing", %{conn: conn} do
      resp =
        conn
        |> post("/boot/error")

      assert json_response(resp, 400)["error"] =~ "mac"
    end
  end

  # ── POST /boot/provisioned ──

  describe "POST /boot/provisioned" do
    test "marks instance as provisioned", %{conn: conn} do
      seed_config_and_instance!()

      resp =
        conn
        |> post("/boot/provisioned?mac=#{@raw_mac}")

      assert json_response(resp, 200) == %{
               "status" => "provisioned",
               "config_mac" => @mac
             }

      assert Repo.get_by!(Instance, config_mac: @mac).status == "provisioned"
    end

    test "returns 404 for unknown MAC", %{conn: conn} do
      resp = conn |> post("/boot/provisioned?mac=00:00:00:00:00:01")
      assert json_response(resp, 404)["error"] =~ "no instance"
    end

    test "returns 400 when mac is missing", %{conn: conn} do
      resp = conn |> post("/boot/provisioned")
      assert json_response(resp, 400)["error"] =~ "mac"
    end
  end

  # ── POST /boot/deployed ──

  describe "POST /boot/deployed" do
    test "marks instance as deployed", %{conn: conn} do
      seed_config_and_instance!()

      resp =
        conn
        |> post("/boot/deployed?mac=#{@raw_mac}")

      assert json_response(resp, 200) == %{
               "status" => "deployed",
               "config_mac" => @mac
             }

      assert Repo.get_by!(Instance, config_mac: @mac).status == "deployed"
    end

    test "returns 404 for unknown MAC", %{conn: conn} do
      resp = conn |> post("/boot/deployed?mac=00:00:00:00:00:01")
      assert json_response(resp, 404)["error"] =~ "no instance"
    end
  end

  # ── POST /boot/progress ──

  describe "POST /boot/progress" do
    test "updates provision_stage", %{conn: conn} do
      seed_config_and_instance!()

      resp =
        conn
        |> put_req_header("content-type", "application/json")
        |> post("/boot/progress?mac=#{@raw_mac}", Jason.encode!(%{"stage" => "image_downloaded"}))

      body = json_response(resp, 200)
      assert body["provision_stage"] == "image_downloaded"
      assert body["config_mac"] == @mac

      assert Repo.get_by!(Instance, config_mac: @mac).provision_stage == "image_downloaded"
    end

    test "returns 400 when stage is missing", %{conn: conn} do
      seed_config_and_instance!()

      resp =
        conn
        |> put_req_header("content-type", "application/json")
        |> post("/boot/progress?mac=#{@raw_mac}", Jason.encode!(%{}))

      assert json_response(resp, 400)["error"] =~ "stage"
    end

    test "returns 404 for unknown MAC", %{conn: conn} do
      resp =
        conn
        |> put_req_header("content-type", "application/json")
        |> post("/boot/progress?mac=00:00:00:00:00:01", Jason.encode!(%{"stage" => "test"}))

      assert json_response(resp, 404)["error"] =~ "no instance"
    end
  end

  # ── POST /boot/reset ──

  describe "POST /boot/reset" do
    test "resets instance to created and clears provision_stage", %{conn: conn} do
      seed_config_and_instance!()

      # move to provisioned with a stage
      Repo.get_by!(Instance, config_mac: @mac)
      |> Ecto.Changeset.change(status: "provisioned", provision_stage: "image_written")
      |> Repo.update!()

      resp =
        conn
        |> post("/boot/reset?mac=#{@raw_mac}")

      assert json_response(resp, 200) == %{
               "status" => "created",
               "config_mac" => @mac
             }

      instance = Repo.get_by!(Instance, config_mac: @mac)
      assert instance.status == "created"
      assert instance.provision_stage == nil
    end

    test "returns 404 for unknown MAC", %{conn: conn} do
      resp = conn |> post("/boot/reset?mac=00:00:00:00:00:01")
      assert json_response(resp, 404)["error"] =~ "no instance"
    end
  end

  # ── GET /boot/config ──

  describe "GET /boot/config" do
    test "returns image_url, distro, and hostname", %{conn: conn} do
      seed_config_and_instance!()

      resp =
        conn
        |> get("/boot/config?mac=#{@raw_mac}")

      body = json_response(resp, 200)
      assert body["distro"] == "ubuntu"
      assert body["image_url"] =~ "noble-server-cloudimg"
      assert body["hostname"] == "testvm"
    end

    test "returns 404 for unknown MAC", %{conn: conn} do
      resp = conn |> get("/boot/config?mac=00:00:00:00:00:01")
      assert json_response(resp, 404)["error"] =~ "no instance"
    end

    test "returns 400 when mac is missing", %{conn: conn} do
      resp = conn |> get("/boot/config")
      assert json_response(resp, 400)["error"] =~ "mac"
    end
  end
end
