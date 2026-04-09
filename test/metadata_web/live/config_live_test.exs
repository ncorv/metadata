defmodule MetadataWeb.ConfigLiveTest do
  use MetadataWeb.ConnCase, async: true

  alias Metadata.Repo
  alias Metadata.Models.Config

  @raw_mac "52:54:00:39:2b:a8"
  @mac "525400392ba8"

  defp create_config!(attrs \\ %{}) do
    defaults = %{mac: @raw_mac, hostname: "testvm", timezone: "UTC"}

    {:ok, config} =
      %Config{}
      |> Config.changeset(Map.merge(defaults, attrs))
      |> Repo.insert()

    config
  end

  describe "Index" do
    test "lists configs", %{conn: conn} do
      create_config!()

      {:ok, _view, html} = live(conn, ~p"/dashboard/configs")

      assert html =~ "Configs"
      assert html =~ @mac
      assert html =~ "testvm"
      assert html =~ "UTC"
    end

    test "shows empty state", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/dashboard/configs")
      assert html =~ "No configs yet"
    end

    test "navigates to new form", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/dashboard/configs")
      assert view |> element("a", "New Config") |> render_click()

      assert_patch(view, ~p"/dashboard/configs/new")
    end

    test "creates config", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/dashboard/configs/new")

      yaml = "#cloud-config\nhostname: newhost\ntimezone: America/New_York\n"

      assert view
             |> element("#config-form")
             |> render_submit(%{
               "config[mac]" => "AA:BB:CC:DD:EE:FF",
               "config[yaml_content]" => yaml
             })

      assert_patch(view, ~p"/dashboard/configs")

      html = render(view)
      assert html =~ "Config created"
      assert html =~ "newhost"
    end

    test "deletes config", %{conn: conn} do
      create_config!()

      {:ok, view, _html} = live(conn, ~p"/dashboard/configs")

      assert view
             |> element("button[phx-click='delete'][phx-value-mac='#{@mac}']")
             |> render_click()

      html = render(view)
      assert html =~ "Config deleted"
      refute html =~ "testvm"
    end
  end

  describe "Show" do
    test "shows config details", %{conn: conn} do
      create_config!()

      {:ok, _view, html} = live(conn, ~p"/dashboard/configs/#{@mac}")

      assert html =~ @mac
      assert html =~ "testvm"
      assert html =~ "UTC"
      assert html =~ "Basic Info"
    end

    test "redirects for unknown MAC", %{conn: conn} do
      assert {:error, {:live_redirect, %{to: "/dashboard/configs"}}} =
               live(conn, ~p"/dashboard/configs/000000000001")
    end

    test "deletes from show page", %{conn: conn} do
      create_config!()

      {:ok, view, _html} = live(conn, ~p"/dashboard/configs/#{@mac}")

      assert view |> element("button[phx-click='delete']") |> render_click()

      assert_redirect(view, ~p"/dashboard/configs")
    end
  end
end
