defmodule MetadataWeb.InstanceLiveTest do
  use MetadataWeb.ConnCase, async: true

  alias Metadata.Repo
  alias Metadata.Models.{Config, Instance}

  @mac "525400392ba8"
  @raw_mac "52:54:00:39:2b:a8"

  defp create_config! do
    {:ok, config} =
      %Config{}
      |> Config.changeset(%{mac: @raw_mac, hostname: "testvm", timezone: "UTC"})
      |> Repo.insert()

    config
  end

  defp create_instance!(config) do
    {:ok, instance} =
      %Instance{}
      |> Instance.changeset(%{
        config_mac: config.mac,
        distro: "ubuntu",
        image_url: "https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img"
      })
      |> Repo.insert()

    instance
  end

  describe "Index" do
    test "lists instances", %{conn: conn} do
      config = create_config!()
      create_instance!(config)

      {:ok, _view, html} = live(conn, ~p"/dashboard/instances")

      assert html =~ "Instances"
      assert html =~ @mac
      assert html =~ "ubuntu"
      assert html =~ "created"
    end

    test "shows empty state", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/dashboard/instances")
      assert html =~ "No instances yet"
    end

    test "navigates to new form", %{conn: conn} do
      create_config!()

      {:ok, view, _html} = live(conn, ~p"/dashboard/instances")
      assert view |> element("a", "New Instance") |> render_click()

      assert_patch(view, ~p"/dashboard/instances/new")
    end

    test "creates instance", %{conn: conn} do
      config = create_config!()

      {:ok, view, _html} = live(conn, ~p"/dashboard/instances/new")

      assert view
             |> form("#instance-form", instance: %{
               config_mac: config.mac,
               distro: "ubuntu",
               image_url: "https://example.com/image.img"
             })
             |> render_submit()

      assert_patch(view, ~p"/dashboard/instances")

      html = render(view)
      assert html =~ "Instance created"
      assert html =~ "ubuntu"
    end

    test "deletes instance", %{conn: conn} do
      config = create_config!()
      create_instance!(config)

      {:ok, view, _html} = live(conn, ~p"/dashboard/instances")

      assert view
             |> element("button[phx-click='delete'][phx-value-mac='#{@mac}']")
             |> render_click()

      html = render(view)
      assert html =~ "Instance deleted"
      refute html =~ "ubuntu"
    end

    test "resets instance", %{conn: conn} do
      config = create_config!()
      instance = create_instance!(config)

      # Move to provisioned
      instance
      |> Ecto.Changeset.change(status: "provisioned", provision_stage: "image_written")
      |> Repo.update!()

      {:ok, view, _html} = live(conn, ~p"/dashboard/instances")

      assert view
             |> element("button[phx-click='reset'][phx-value-mac='#{@mac}']")
             |> render_click()

      html = render(view)
      assert html =~ "Instance reset"
      assert html =~ "created"
    end

    test "instance list updates via PubSub when instance status changes externally", %{conn: conn} do
      config = create_config!()
      create_instance!(config)

      {:ok, view, html} = live(conn, ~p"/dashboard/instances")
      assert html =~ "created"

      # Change status through context (triggers PubSub)
      {:ok, _} = Metadata.Instances.mark_deployed(@mac)

      html = render(view)
      assert html =~ "deployed"
    end

    test "instance list updates via PubSub when instance is deleted externally", %{conn: conn} do
      config = create_config!()
      instance = create_instance!(config)

      {:ok, view, html} = live(conn, ~p"/dashboard/instances")
      assert html =~ "ubuntu"

      # Delete through context (triggers PubSub)
      {:ok, _} = Metadata.Instances.delete_instance(instance)

      html = render(view)
      refute html =~ "ubuntu"
    end
  end

  describe "Show" do
    test "shows instance details", %{conn: conn} do
      config = create_config!()
      create_instance!(config)

      {:ok, _view, html} = live(conn, ~p"/dashboard/instances/#{@mac}")

      assert html =~ @mac
      assert html =~ "ubuntu"
      assert html =~ "created"
      assert html =~ "testvm"
    end

    test "redirects for unknown MAC", %{conn: conn} do
      assert {:error, {:live_redirect, %{to: "/dashboard/instances"}}} =
               live(conn, ~p"/dashboard/instances/000000000001")
    end

    test "deletes from show page", %{conn: conn} do
      config = create_config!()
      create_instance!(config)

      {:ok, view, _html} = live(conn, ~p"/dashboard/instances/#{@mac}")

      assert view |> element("button[phx-click='delete']") |> render_click()

      assert_redirect(view, ~p"/dashboard/instances")
    end

    test "resets from show page", %{conn: conn} do
      config = create_config!()
      instance = create_instance!(config)

      instance
      |> Ecto.Changeset.change(status: "provisioned", provision_stage: "image_written")
      |> Repo.update!()

      {:ok, view, _html} = live(conn, ~p"/dashboard/instances/#{@mac}")

      assert view |> element("button[phx-click='reset']") |> render_click()

      html = render(view)
      assert html =~ "Instance reset"
      assert html =~ "created"
    end

    test "show page updates via PubSub when instance changes externally", %{conn: conn} do
      config = create_config!()
      create_instance!(config)

      {:ok, view, html} = live(conn, ~p"/dashboard/instances/#{@mac}")
      assert html =~ "created"

      # Change status through context (triggers PubSub)
      {:ok, _} = Metadata.Instances.mark_provisioned(@mac)

      html = render(view)
      assert html =~ "provisioned"
    end

    test "show page redirects when instance deleted externally", %{conn: conn} do
      config = create_config!()
      instance = create_instance!(config)

      {:ok, view, _html} = live(conn, ~p"/dashboard/instances/#{@mac}")

      # Delete through context (triggers PubSub)
      {:ok, _} = Metadata.Instances.delete_instance(instance)

      assert_redirect(view, ~p"/dashboard/instances")
    end
  end
end
