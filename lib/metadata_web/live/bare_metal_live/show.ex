defmodule MetadataWeb.BareMetalLive.Show do
  @moduledoc """
  LiveView for the bare metal host detail page.

  Displays BMC connection details and provides live power-management controls
  using Redfish (preferred) or IPMI as fallback. Power state is fetched
  asynchronously on mount and can be refreshed on demand.

  Also embeds the IPMI control panel LiveComponent and a hardware inventory
  section populated by the Redfish crawler. The crawler streams live progress
  events ... each URL discovered, scanned, or errored ... into a terminal-style
  log that updates in real time as the crawl proceeds.

  ## Collapsible sections

  Every card except "Host Info" collapses/expands by clicking its header:

  - `show_bmc` ... BMC Power Control, starts open
  - `show_kvm` ... KVM Console, starts collapsed
  - `show_ipmi` ... IPMI Control Panel, starts collapsed
  - `show_inventory` ... Hardware Inventory, starts collapsed

  ## KVM / console access

  The KVM Console card creates an authenticated BMC session on first expand
  via `KvmSession.create/1`, which auto-detects the BMC vendor:

  - **Supermicro**: Logs in to the BMC web UI, extracts the SID cookie and
    `entry_value` token from the HTML5 bootstrap page. Serves noVNC in an
    iframe with the WebSocket path routed through `BmcVncProxyHandler`.
  - **ASRock**: Logs in via the JSON API, extracts session cookies. The
    `BmcKvmAssetsController` proxies `viewer.html` (with WebSocket URL
    rewriting injected) and all its JS/CSS/image assets through Phoenix.

  In both cases a `:gun`-based WebSocket bridge (`BmcVncProxyHandler`)
  forwards binary frames bidirectionally between the browser and the BMC.
  Session tokens are stored in `BmcVncSessions` ETS and cleaned up on
  card collapse or LiveView termination.
  """

  use MetadataWeb, :live_view

  alias Metadata.BareMetals
  alias Metadata.Models.BareMetal
  alias Metadata.BMC.Redfish
  alias Metadata.BMC.IPMI
  alias Metadata.BMC.RedfishCrawler
  alias Metadata.HardwareComponents
  alias Metadata.BMC.KvmSession
  alias Metadata.BmcVncSessions

  # Depth-based left-border colors for the crawl tree.
  @depth_colors ["#6366f1", "#3b82f6", "#06b6d4", "#10b981", "#84cc16", "#f59e0b"]

  # Badge colors per component type.
  @component_colors %{
    cpu: "#f97316",
    memory: "#a855f7",
    hard_disk: "#3b82f6",
    power_supply: "#eab308",
    pci_device: "#6366f1",
    network_device: "#06b6d4"
  }

  @impl true
  def mount(%{"mac" => mac}, _session, socket) do
    bare_metal = BareMetals.get_bare_metal(mac)

    if bare_metal do
      normalized = BareMetal.do_normalize_mac(mac)

      if connected?(socket) do
        Phoenix.PubSub.subscribe(Metadata.PubSub, "bare_metal:#{normalized}")
        send(self(), :load_power_state)
      end

      {:ok,
       socket
       |> assign(:page_title, bare_metal.hostname || normalized)
       |> assign(:mac, normalized)
       |> assign(:bare_metal, bare_metal)
       |> assign(:power_state, :loading)
       |> assign(:bmc_busy, false)
       |> assign(:crawl_busy, false)
       |> assign(:crawl_log, [])
       |> assign(:show_bmc, true)
       |> assign(:show_kvm, false)
       |> assign(:kvm_state, nil)
       |> assign(:kvm_vendor, nil)
       |> assign(:show_ipmi, false)
       |> assign(:show_inventory, false)
       |> assign(:hardware_components, HardwareComponents.list_for_mac(normalized))}
    else
      {:ok,
       socket
       |> put_flash(:error, "Bare metal host not found")
       |> push_navigate(to: ~p"/dashboard/bare-metals")}
    end
  end

  # ---------------------------------------------------------------------------
  # Events
  # ---------------------------------------------------------------------------

  @impl true
  def handle_event("delete", _, socket) do
    {:ok, _} = BareMetals.delete_bare_metal(socket.assigns.bare_metal)

    {:noreply,
     socket
     |> put_flash(:info, "Bare metal host deleted")
     |> push_navigate(to: ~p"/dashboard/bare-metals")}
  end

  def handle_event("refresh_power", _, socket) do
    send(self(), :load_power_state)
    {:noreply, assign(socket, :power_state, :loading)}
  end

  def handle_event("power_action", %{"action" => action}, socket) do
    dispatch_bmc_action(socket, {:power, action})
  end

  def handle_event("pxe_boot_once", _, socket) do
    dispatch_bmc_action(socket, :pxe_boot_once)
  end

  def handle_event("mc_reset_cold", _, socket) do
    dispatch_bmc_action(socket, :mc_reset_cold)
  end

  def handle_event("crawl_redfish", _, socket) do
    parent = self()
    bare_metal = socket.assigns.bare_metal
    mac = socket.assigns.mac

    Task.start(fn ->
      result = RedfishCrawler.crawl(bare_metal, mac, parent)
      send(parent, {:crawl_result, result})
    end)

    {:noreply,
     socket
     |> assign(:crawl_busy, true)
     |> assign(:crawl_log, [])}
  end

  def handle_event("toggle_bmc", _, socket) do
    {:noreply, assign(socket, :show_bmc, !socket.assigns.show_bmc)}
  end

  def handle_event("toggle_kvm", _, socket) do
    new_show = !socket.assigns.show_kvm

    socket =
      cond do
        new_show ->
          # Opening ... always create a fresh BMC session. Clean up any stale
          # token first (can remain if the card was closed while :connecting
          # and the background task completed afterwards).
          case socket.assigns.kvm_state do
            token when is_binary(token) -> BmcVncSessions.delete(token)
            _ -> :ok
          end

          parent = self()
          bare_metal = socket.assigns.bare_metal

          Task.start(fn ->
            result = KvmSession.create(bare_metal)
            send(parent, {:kvm_session_result, result})
          end)

          assign(socket, :kvm_state, :connecting)

        not new_show ->
          # Closing ... always clean up whatever session we have
          case socket.assigns.kvm_state do
            token when is_binary(token) -> BmcVncSessions.delete(token)
            _ -> :ok
          end

          assign(socket, :kvm_state, nil)
      end

    {:noreply, assign(socket, :show_kvm, new_show)}
  end

  def handle_event("toggle_ipmi", _, socket) do
    {:noreply, assign(socket, :show_ipmi, !socket.assigns.show_ipmi)}
  end

  def handle_event("toggle_inventory", _, socket) do
    {:noreply, assign(socket, :show_inventory, !socket.assigns.show_inventory)}
  end

  # ---------------------------------------------------------------------------
  # Info
  # ---------------------------------------------------------------------------

  @impl true
  def handle_info(:load_power_state, socket) do
    parent = self()
    bare_metal = socket.assigns.bare_metal

    Task.start(fn ->
      result = fetch_power_state(bare_metal)
      send(parent, {:power_state_result, result})
    end)

    {:noreply, socket}
  end

  def handle_info({:power_state_result, result}, socket) do
    {:noreply, assign(socket, :power_state, result)}
  end

  def handle_info({:bmc_action_result, :ok}, socket) do
    Process.sleep(1_000)
    send(self(), :load_power_state)

    {:noreply,
     socket
     |> assign(:bmc_busy, false)
     |> assign(:power_state, :loading)}
  end

  def handle_info({:bmc_action_result, {:error, reason}}, socket) do
    {:noreply,
     socket
     |> assign(:bmc_busy, false)
     |> put_flash(:error, reason)}
  end

  # Crawl progress ... URL discovered and queued
  def handle_info({:crawl_progress, :queued, %{url: url, parent: parent, depth: depth}}, socket) do
    if Enum.any?(socket.assigns.crawl_log, &(&1.url == url)) do
      {:noreply, socket}
    else
      entry = %{
        url: url,
        short_url: uri_path(url),
        depth: depth,
        status: :queued,
        parent_url: parent,
        component_type: nil,
        links_found: nil,
        reason: nil
      }

      {:noreply, update(socket, :crawl_log, &(&1 ++ [entry]))}
    end
  end

  # Crawl progress ... URL now being fetched
  def handle_info({:crawl_progress, :scanning, %{url: url}}, socket) do
    {:noreply, update_log_entry(socket, url, &Map.put(&1, :status, :scanning))}
  end

  # Crawl progress ... URL fetched, component classified (or not)
  def handle_info({:crawl_progress, :done, %{url: url, component: component, links_found: n}}, socket) do
    {:noreply,
     update_log_entry(socket, url, fn entry ->
       entry
       |> Map.put(:status, :done)
       |> Map.put(:component_type, component)
       |> Map.put(:links_found, n)
     end)}
  end

  # Crawl progress ... URL fetch failed
  def handle_info({:crawl_progress, :error, %{url: url, reason: reason}}, socket) do
    {:noreply,
     update_log_entry(socket, url, fn entry ->
       entry |> Map.put(:status, :error) |> Map.put(:reason, reason)
     end)}
  end

  # Crawl finished ... reload components table from DB
  def handle_info({:crawl_result, {:ok, count}}, socket) do
    components = HardwareComponents.list_for_mac(socket.assigns.mac)

    {:noreply,
     socket
     |> assign(:crawl_busy, false)
     |> assign(:hardware_components, components)
     |> put_flash(:info, "Crawl complete ... #{count} component(s) found")}
  end

  def handle_info({:crawl_result, {:error, reason}}, socket) do
    {:noreply,
     socket
     |> assign(:crawl_busy, false)
     |> put_flash(:error, "Crawl failed: #{reason}")}
  end

  # KVM session created ... mint a proxy token and store the session.
  # Guard: if show_kvm is now false the card was closed before the background
  # task finished; discard the session rather than storing a token that would
  # never be used (and never cleaned up).
  def handle_info({:kvm_session_result, {:ok, _session}}, %{assigns: %{show_kvm: false}} = socket) do
    {:noreply, assign(socket, :kvm_state, nil)}
  end

  def handle_info({:kvm_session_result, {:ok, session}}, socket) do
    token = :crypto.strong_rand_bytes(16) |> Base.url_encode64(padding: false)
    BmcVncSessions.put(token, session)

    {:noreply,
     socket
     |> assign(:kvm_state, token)
     |> assign(:kvm_vendor, session.vendor)}
  end

  def handle_info({:kvm_session_result, {:error, reason}}, socket) do
    {:noreply,
     socket
     |> assign(:kvm_state, {:error, reason})
     |> put_flash(:error, "KVM session failed: #{reason}")}
  end

  def handle_info({:bare_metal_updated, bare_metal}, socket) do
    {:noreply, assign(socket, :bare_metal, bare_metal)}
  end

  def handle_info({:bare_metal_deleted, _}, socket) do
    {:noreply,
     socket
     |> put_flash(:info, "Bare metal host was deleted")
     |> push_navigate(to: ~p"/dashboard/bare-metals")}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  # ---------------------------------------------------------------------------
  # Terminate
  # ---------------------------------------------------------------------------

  @impl true
  def terminate(_reason, socket) do
    case socket.assigns[:kvm_state] do
      token when is_binary(token) -> BmcVncSessions.delete(token)
      _ -> :ok
    end
  end

  # ---------------------------------------------------------------------------
  # Render
  # ---------------------------------------------------------------------------


  # ---------------------------------------------------------------------------
  # Private helpers
  # ---------------------------------------------------------------------------

  defp power_state_color({:ok, state}) do
    case String.downcase(state) do
      "on" -> "#198754"
      "off" -> "#9ca3af"
      _ -> "#f59e0b"
    end
  end

  defp power_state_color(_), do: "#9ca3af"

  defp render_power_state(%{power_state: :loading} = assigns) do
    ~H"""
    <span style="color: var(--color-text-muted); font-style: italic;">checking…</span>
    """
  end

  defp render_power_state(%{power_state: {:error, reason}} = assigns) do
    assigns = assign(assigns, :error_reason, reason)

    ~H"""
    <span style="color: #dc3545;" title={@error_reason}>Error ... {@error_reason}</span>
    """
  end

  defp render_power_state(%{power_state: {:ok, state}} = assigns) do
    color =
      case String.downcase(state) do
        "on" -> "#198754"
        "off" -> "#9ca3af"
        _ -> "#f59e0b"
      end

    assigns = assigns |> assign(:state, state) |> assign(:color, color)

    ~H"""
    <span style="display: inline-flex; align-items: center; gap: 0.4rem;">
      <span style={"width: 10px; height: 10px; border-radius: 50%; background: #{@color}; display: inline-block; flex-shrink: 0;"}></span>
      <strong style={"color: #{@color}"}>{@state}</strong>
    </span>
    """
  end

  defp update_log_entry(socket, url, fun) do
    log =
      Enum.map(socket.assigns.crawl_log, fn entry ->
        if entry.url == url, do: fun.(entry), else: entry
      end)

    assign(socket, :crawl_log, log)
  end

  defp uri_path(url) do
    case URI.parse(url) do
      %URI{path: path} when is_binary(path) -> path
      _ -> url
    end
  end

  defp depth_color(depth),
    do: Enum.at(@depth_colors, rem(depth, length(@depth_colors)))

  defp component_color(type),
    do: Map.get(@component_colors, type, "#9ca3af")

  defp status_color(:queued), do: "#475569"
  defp status_color(:scanning), do: "#93c5fd"
  defp status_color(:done), do: "#4ade80"
  defp status_color(:error), do: "#f87171"
  defp status_color(_), do: "#94a3b8"

  defp status_icon(:queued), do: "○"
  defp status_icon(:scanning), do: "▶"
  defp status_icon(:done), do: "✓"
  defp status_icon(:error), do: "✗"
  defp status_icon(_), do: "·"

  defp dispatch_bmc_action(socket, action) do
    parent = self()
    bare_metal = socket.assigns.bare_metal

    Task.start(fn ->
      result = execute_bmc_action(bare_metal, action)
      send(parent, {:bmc_action_result, result})
    end)

    {:noreply, assign(socket, :bmc_busy, true)}
  end

  defp execute_bmc_action(%{redfish_endpoint: ep} = bare_metal, {:power, action})
       when is_binary(ep) and ep != "" do
    Redfish.power_action(bare_metal, map_redfish_action(action))
  end

  defp execute_bmc_action(bare_metal, {:power, action}) do
    IPMI.power_action(bare_metal, map_ipmi_action(action))
  end

  defp execute_bmc_action(%{redfish_endpoint: ep} = bare_metal, :pxe_boot_once)
       when is_binary(ep) and ep != "" do
    Redfish.set_pxe_boot_once(bare_metal)
  end

  defp execute_bmc_action(bare_metal, :pxe_boot_once) do
    IPMI.set_pxe_boot_once(bare_metal)
  end

  defp execute_bmc_action(bare_metal, :mc_reset_cold) do
    IPMI.mc_reset_cold(bare_metal)
  end

  defp map_redfish_action("on"), do: "On"
  defp map_redfish_action("force_off"), do: "ForceOff"
  defp map_redfish_action("graceful_restart"), do: "GracefulRestart"
  defp map_redfish_action("force_restart"), do: "ForceRestart"
  defp map_redfish_action(other), do: other

  defp map_ipmi_action("on"), do: "on"
  defp map_ipmi_action("force_off"), do: "off"
  defp map_ipmi_action("graceful_restart"), do: "soft"
  defp map_ipmi_action("force_restart"), do: "reset"
  defp map_ipmi_action(other), do: other

  defp fetch_power_state(%{redfish_endpoint: ep} = bare_metal)
       when is_binary(ep) and ep != "" do
    Redfish.get_power_state(bare_metal)
  end

  defp fetch_power_state(bare_metal) do
    IPMI.get_power_state(bare_metal)
  end
end
