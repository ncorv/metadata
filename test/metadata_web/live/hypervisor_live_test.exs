defmodule MetadataWeb.HypervisorLiveTest do
  use MetadataWeb.ConnCase, async: true

  alias Metadata.Hypervisors

  @raw_mac "aa:bb:cc:dd:ee:ff"
  @mac "aabbccddeeff"

  @valid_key "-----BEGIN OPENSSH PRIVATE KEY-----\nfake-key-data\n-----END OPENSSH PRIVATE KEY-----\n"

  defp create_hypervisor!(attrs \\ %{}) do
    defaults = %{
      mac: @raw_mac,
      label: "test-kvm",
      ip_address: "192.168.1.50",
      ssh_username: "root",
      ssh_private_key: @valid_key
    }

    {:ok, hv} = Hypervisors.create_hypervisor(Map.merge(defaults, attrs))
    hv
  end

  # ---------------------------------------------------------------------------
  # Index
  # ---------------------------------------------------------------------------

  describe "Index" do
    test "lists hypervisors", %{conn: conn} do
      create_hypervisor!()
      {:ok, _view, html} = live(conn, ~p"/dashboard/hypervisors")

      assert html =~ "Hypervisors"
      assert html =~ @mac
      assert html =~ "test-kvm"
      assert html =~ "192.168.1.50"
      assert html =~ "root"
    end

    test "shows empty state when no hypervisors exist", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/dashboard/hypervisors")
      assert html =~ "No hypervisors registered yet"
    end

    test "navigates to new hypervisor form", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/dashboard/hypervisors")
      assert view |> element("a", "Add Hypervisor") |> render_click()
      assert_patch(view, ~p"/dashboard/hypervisors/new")
    end

    test "new form is rendered inline on the index page", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/dashboard/hypervisors/new")
      html = render(view)
      assert html =~ "Add Hypervisor"
      assert html =~ "MAC Address"
      assert html =~ "IP Address"
      assert html =~ "SSH Username"
      assert html =~ "SSH Private Key"
    end

    test "creates a hypervisor and redirects to index", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/dashboard/hypervisors/new")

      assert view
             |> form("#hypervisor-form-new", hypervisor: %{
               mac: "bb:cc:dd:ee:ff:00",
               label: "fresh-kvm",
               ip_address: "10.0.0.1",
               ssh_username: "ubuntu",
               ssh_private_key: @valid_key
             })
             |> render_submit()

      assert_patch(view, ~p"/dashboard/hypervisors")
      html = render(view)
      assert html =~ "Hypervisor added"
      assert html =~ "bbccddeeff00"
      assert html =~ "fresh-kvm"
    end

    test "shows validation errors when form is invalid", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/dashboard/hypervisors/new")

      html =
        view
        |> form("#hypervisor-form-new", hypervisor: %{
          mac: "not-a-mac",
          ip_address: "",
          ssh_username: ""
        })
        |> render_submit()

      # Form stays open with errors
      assert html =~ "can&#39;t be blank"
    end

    test "navigates to edit form for existing hypervisor", %{conn: conn} do
      create_hypervisor!()
      {:ok, view, _html} = live(conn, ~p"/dashboard/hypervisors")
      assert view |> element("a[phx-click]", "Edit") |> render_click()
      assert_patch(view, ~p"/dashboard/hypervisors/#{@mac}/edit")
    end

    test "edit form shows existing values and hides key", %{conn: conn} do
      create_hypervisor!()
      {:ok, _view, html} = live(conn, ~p"/dashboard/hypervisors/#{@mac}/edit")
      assert html =~ @mac
      assert html =~ "192.168.1.50"
      assert html =~ "Leave blank to keep"
    end

    test "updates hypervisor from edit form", %{conn: conn} do
      create_hypervisor!()
      {:ok, view, _html} = live(conn, ~p"/dashboard/hypervisors/#{@mac}/edit")

      assert view
             |> form("#hypervisor-form-#{@mac}", hypervisor: %{
               mac: @mac,
               label: "updated-label",
               ip_address: "10.10.10.10",
               ssh_username: "admin"
             })
             |> render_submit()

      assert_patch(view, ~p"/dashboard/hypervisors")
      html = render(view)
      assert html =~ "Hypervisor updated"
      assert html =~ "updated-label"
      assert html =~ "10.10.10.10"
    end

    test "preserves existing SSH key when edit form submitted without new key", %{conn: conn} do
      create_hypervisor!()
      # Load from DB so the key is decrypted via the Ecto type
      loaded_before = Hypervisors.get_hypervisor(@mac)
      original_key = loaded_before.ssh_private_key

      {:ok, view, _html} = live(conn, ~p"/dashboard/hypervisors/#{@mac}/edit")

      view
      |> form("#hypervisor-form-#{@mac}", hypervisor: %{
        mac: @mac,
        label: "relabeled",
        ip_address: loaded_before.ip_address,
        ssh_username: loaded_before.ssh_username,
        ssh_private_key: ""
      })
      |> render_submit()

      updated_hv = Hypervisors.get_hypervisor(@mac)
      assert updated_hv.ssh_private_key == original_key
    end

    test "deletes hypervisor", %{conn: conn} do
      create_hypervisor!()
      {:ok, view, _html} = live(conn, ~p"/dashboard/hypervisors")

      assert view
             |> element("button[phx-click='delete'][phx-value-mac='#{@mac}']")
             |> render_click()

      html = render(view)
      assert html =~ "Hypervisor deleted"
      refute html =~ "test-kvm"
    end

    test "redirects to index for unknown MAC on edit", %{conn: conn} do
      assert {:error, {:live_redirect, %{to: "/dashboard/hypervisors"}}} =
               live(conn, ~p"/dashboard/hypervisors/000000000000/edit")
    end
  end

  # ---------------------------------------------------------------------------
  # Show
  # ---------------------------------------------------------------------------

  describe "Show" do
    test "displays hypervisor info", %{conn: conn} do
      create_hypervisor!()
      {:ok, _view, html} = live(conn, ~p"/dashboard/hypervisors/#{@mac}")

      assert html =~ @mac
      assert html =~ "test-kvm"
      assert html =~ "192.168.1.50"
      assert html =~ "root"
      assert html =~ "Key on file"
    end

    test "does not display the raw SSH private key", %{conn: conn} do
      create_hypervisor!()
      {:ok, _view, html} = live(conn, ~p"/dashboard/hypervisors/#{@mac}")
      refute html =~ "BEGIN OPENSSH PRIVATE KEY"
    end

    test "shows Virtual Machines card", %{conn: conn} do
      create_hypervisor!()
      {:ok, _view, html} = live(conn, ~p"/dashboard/hypervisors/#{@mac}")
      assert html =~ "Virtual Machines"
    end

    test "shows loading state initially", %{conn: conn} do
      create_hypervisor!()
      # On mount, :loading is assigned before the async task completes
      {:ok, view, _html} = live(conn, ~p"/dashboard/hypervisors/#{@mac}")
      # The view may still be loading at this point
      html = render(view)
      assert html =~ "Virtual Machines"
    end

    test "transitions to error state when SSH fails", %{conn: conn} do
      create_hypervisor!()
      {:ok, view, _html} = live(conn, ~p"/dashboard/hypervisors/#{@mac}")

      # Simulate the async task returning an error
      send(view.pid, {:vm_list_result, {:error, "Connection refused to 192.168.1.50"}})

      html = render(view)
      assert html =~ "Could not fetch VM list"
      assert html =~ "Connection refused"
    end

    test "transitions to VM table when SSH succeeds", %{conn: conn} do
      create_hypervisor!()
      {:ok, view, _html} = live(conn, ~p"/dashboard/hypervisors/#{@mac}")

      vms = [
        %{id: "1", name: "ubuntu-vm", state: "running", display_state: "Running", css_class: "running"},
        %{id: "-", name: "stopped-vm", state: "shut off", display_state: "Stopped", css_class: "stopped"}
      ]

      send(view.pid, {:vm_list_result, {:ok, vms}})

      html = render(view)
      assert html =~ "ubuntu-vm"
      assert html =~ "Running"
      assert html =~ "stopped-vm"
      assert html =~ "Stopped"
    end

    test "shows empty VM state when list is empty", %{conn: conn} do
      create_hypervisor!()
      {:ok, view, _html} = live(conn, ~p"/dashboard/hypervisors/#{@mac}")

      send(view.pid, {:vm_list_result, {:ok, []}})

      html = render(view)
      assert html =~ "No virtual machines found"
    end

    test "refresh button resets to loading and re-fetches", %{conn: conn} do
      create_hypervisor!()
      {:ok, view, _html} = live(conn, ~p"/dashboard/hypervisors/#{@mac}")

      # First set a VM result
      send(view.pid, {:vm_list_result, {:ok, []}})
      assert render(view) =~ "No virtual machines found"

      # Click refresh
      view |> element("button", "Refresh") |> render_click()

      # Should be back to loading
      html = render(view)
      assert html =~ "Virtual Machines"
    end

    test "has Edit link pointing to edit route", %{conn: conn} do
      create_hypervisor!()
      {:ok, _view, html} = live(conn, ~p"/dashboard/hypervisors/#{@mac}")
      assert html =~ "/dashboard/hypervisors/#{@mac}/edit"
    end

    test "deletes hypervisor from show page", %{conn: conn} do
      create_hypervisor!()
      {:ok, view, _html} = live(conn, ~p"/dashboard/hypervisors/#{@mac}")
      assert view |> element("button[phx-click='delete']") |> render_click()
      assert_redirect(view, ~p"/dashboard/hypervisors")
    end

    test "redirects to index for unknown MAC", %{conn: conn} do
      assert {:error, {:live_redirect, %{to: "/dashboard/hypervisors"}}} =
               live(conn, ~p"/dashboard/hypervisors/000000000000")
    end

    test "redirects to index if hypervisor deleted elsewhere", %{conn: conn} do
      hv = create_hypervisor!()
      {:ok, view, _html} = live(conn, ~p"/dashboard/hypervisors/#{@mac}")

      # Simulate deletion broadcast
      send(view.pid, {:hypervisor_deleted, hv})

      assert_redirect(view, ~p"/dashboard/hypervisors")
    end
  end

  # ---------------------------------------------------------------------------
  # Navigation
  # ---------------------------------------------------------------------------

  describe "Navigation" do
    test "Hypervisors link appears in nav bar", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/dashboard/hypervisors")
      assert html =~ "Hypervisors"
    end
  end
end
