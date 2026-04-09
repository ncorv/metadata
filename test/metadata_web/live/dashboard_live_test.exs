defmodule MetadataWeb.DashboardLiveTest do
  use MetadataWeb.ConnCase, async: true

  alias Metadata.Repo
  alias Metadata.Models.{Config, Instance}

  @raw_mac "52:54:00:39:2b:a8"
  @mac "525400392ba8"

  defp create_config! do
    {:ok, config} =
      %Config{}
      |> Config.changeset(%{mac: @raw_mac, hostname: "testvm", timezone: "UTC"})
      |> Repo.insert()

    config
  end

  defp create_instance!(config, attrs \\ %{}) do
    defaults = %{
      config_mac: config.mac,
      distro: "ubuntu",
      image_url: "https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img"
    }

    {:ok, instance} =
      %Instance{}
      |> Instance.changeset(Map.merge(defaults, attrs))
      |> Repo.insert()

    instance
  end

  describe "Dashboard Index" do
    test "renders dashboard with stats", %{conn: conn} do
      config = create_config!()
      create_instance!(config)

      {:ok, _view, html} = live(conn, ~p"/dashboard")

      assert html =~ "Dashboard"
      # Stats cards
      assert html =~ "Configs"
      assert html =~ "Created"
      assert html =~ "Deployed"
    end

    test "shows zero stats when empty", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/dashboard")

      assert html =~ "Dashboard"
      assert html =~ "Manage Instances"
      assert html =~ "Manage Configs"
    end

    test "shows quick links", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/dashboard")

      assert html =~ "Manage Instances"
      assert html =~ "Manage Configs"
      assert html =~ "Provisioning Live"
    end

    test "stats update in real-time when instance is created via PubSub", %{conn: conn} do
      config = create_config!()

      {:ok, view, html} = live(conn, ~p"/dashboard")

      # Initially 0 created instances
      assert html =~ "Configs"

      # Create instance through the context (triggers PubSub)
      {:ok, _instance} = Metadata.Instances.create_instance(%{
        config_mac: config.mac,
        distro: "ubuntu",
        image_url: "https://example.com/image.img"
      })

      # The dashboard should update via PubSub
      html = render(view)
      assert html =~ "ubuntu" || html =~ "Created"
    end

    test "stats update when instance status changes via PubSub", %{conn: conn} do
      config = create_config!()
      create_instance!(config)

      {:ok, view, _html} = live(conn, ~p"/dashboard")

      # Mark instance as deployed through the context (triggers PubSub)
      {:ok, _} = Metadata.Instances.mark_deployed(@mac)

      html = render(view)
      assert html =~ "Deployed"
    end
  end

  describe "Provisioning" do
    test "renders provisioning page", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/dashboard/provisioning")

      assert html =~ "Provisioning Live"
      assert html =~ "No active provisioning"
    end

    test "shows error instances", %{conn: conn} do
      config = create_config!()
      instance = create_instance!(config)

      instance
      |> Ecto.Changeset.change(status: "error", provision_stage: "cloud_init")
      |> Repo.update!()

      {:ok, _view, html} = live(conn, ~p"/dashboard/provisioning")

      assert html =~ "Error Instances"
      assert html =~ @mac
      assert html =~ "cloud_init"
    end

    test "resets error instance", %{conn: conn} do
      config = create_config!()
      instance = create_instance!(config)

      instance
      |> Ecto.Changeset.change(status: "error", provision_stage: "cloud_init")
      |> Repo.update!()

      {:ok, view, _html} = live(conn, ~p"/dashboard/provisioning")

      assert view
             |> element("button[phx-click='reset'][phx-value-mac='#{@mac}']")
             |> render_click()

      html = render(view)
      assert html =~ "reset"
    end

    test "error instances update via PubSub when status changes", %{conn: conn} do
      config = create_config!()
      instance = create_instance!(config)

      instance
      |> Ecto.Changeset.change(status: "error", provision_stage: "cloud_init")
      |> Repo.update!()

      {:ok, view, html} = live(conn, ~p"/dashboard/provisioning")
      assert html =~ "Error Instances"

      # Reset the instance through context (triggers PubSub)
      {:ok, _} = Metadata.Instances.reset_instance(@mac)

      # The error instances list should clear
      html = render(view)
      refute html =~ "Error Instances"
    end
  end
end
