defmodule MetadataWeb.HypervisorLive.VM do
  @moduledoc """
  LiveView for inspecting and editing a single VM's domain XML.

  Shows vital stats (memory, vCPUs, disks, NICs) parsed from the domain XML,
  provides an expandable VNC console section (via noVNC proxied through
  Phoenix), and an expandable XML editor with validate/save actions.

  ## VNC console lifecycle

  When the user expands the VNC panel for the first time, the LiveView parses
  the VNC port from `virsh domdisplay`, mints an opaque token, stores
  `{hypervisor, vnc_port}` in `Metadata.VncSessions` under that token, then
  renders an iframe pointing to `/novnc/vnc.html?path=vnc/ws/<token>`.

  The browser loads noVNC from Phoenix's static assets and opens a WebSocket
  to `/vnc/ws/<token>`.  `MetadataWeb.VncProxyPlug` intercepts that upgrade
  request, looks up the token, and hands the connection to
  `MetadataWeb.VncProxyHandler`, which SSHes into the hypervisor and execs
  `nc 127.0.0.1 <vnc_port>` ... bridging the WebSocket to the VNC TCP port with
  no additional software needed on the hypervisor beyond `nc` (netcat).

  The token is deleted from ETS in `terminate/2` (navigating away or tab
  close), which causes subsequent WebSocket reconnect attempts by noVNC to
  receive 404 and stop.
  """

  use MetadataWeb, :live_view

  alias Metadata.Hypervisors
  alias Metadata.Hypervisor.SSH
  alias Metadata.Models.Hypervisor
  alias Metadata.VncSessions

  @vm_state_colors %{
    "running" => "#22c55e",
    "stopped" => "#9ca3af",
    "paused" => "#f59e0b",
    "suspended" => "#8b5cf6",
    "crashed" => "#ef4444",
    "error" => "#ef4444"
  }

  @impl true
  def mount(%{"mac" => mac, "name" => name}, _session, socket) do
    hypervisor = Hypervisors.get_hypervisor(mac)

    if hypervisor do
      normalized = Hypervisor.do_normalize_mac(mac)

      if connected?(socket) do
        Phoenix.PubSub.subscribe(Metadata.PubSub, "hypervisor:#{normalized}")
        send(self(), :load_xml)
        send(self(), :load_display)
        send(self(), :load_vm_state)
      end

      {:ok,
       socket
       |> assign(:page_title, "#{name} ... VM")
       |> assign(:mac, normalized)
       |> assign(:vm_name, name)
       |> assign(:hypervisor, hypervisor)
       |> assign(:xml_state, :loading)
       |> assign(:save_state, :idle)
       |> assign(:validate_state, :idle)
       |> assign(:display_state, :loading)
       |> assign(:vm_stats, nil)
       |> assign(:vm_state, :loading)
       |> assign(:vm_busy, false)
       |> assign(:show_vnc, false)
       |> assign(:show_editor, false)
       # nil | :starting | {:ok, token} | {:error, reason}
       |> assign(:websockify_state, nil)}
    else
      {:ok,
       socket
       |> put_flash(:error, "Hypervisor not found")
       |> push_navigate(to: ~p"/dashboard/hypervisors")}
    end
  end

  # ── Cleanup ──────────────────────────────────────────────────────────────────

  @impl true
  def terminate(_reason, socket) do
    # Deleting the token from ETS causes any subsequent reconnect attempts by
    # noVNC to get a 404 from VncProxyPlug, which stops the retry loop.
    case socket.assigns[:websockify_state] do
      {:ok, token} -> VncSessions.delete(token)
      _ -> :ok
    end
  end

  # ── Events ───────────────────────────────────────────────────────────────────

  @impl true
  def handle_event("refresh_xml", _params, socket) do
    send(self(), :load_xml)
    send(self(), :load_display)
    send(self(), :load_vm_state)

    {:noreply,
     assign(socket,
       xml_state: :loading,
       save_state: :idle,
       validate_state: :idle,
       display_state: :loading,
       vm_state: :loading
     )}
  end

  def handle_event("toggle_vnc", _params, socket) do
    new_show = !socket.assigns.show_vnc

    socket =
      if new_show and socket.assigns.websockify_state == nil do
        send(self(), :start_websockify)
        assign(socket, :websockify_state, :starting)
      else
        socket
      end

    {:noreply, assign(socket, :show_vnc, new_show)}
  end

  def handle_event("toggle_editor", _params, socket) do
    {:noreply, assign(socket, :show_editor, !socket.assigns.show_editor)}
  end

  def handle_event("vm_action", %{"action" => action}, socket) do
    parent = self()
    hypervisor = socket.assigns.hypervisor
    vm_name = socket.assigns.vm_name

    Task.start(fn ->
      result =
        case action do
          "shutdown" -> SSH.shutdown_vm(hypervisor, vm_name)
          "force_off" -> SSH.destroy_vm(hypervisor, vm_name)
          "restart" -> SSH.reboot_vm(hypervisor, vm_name)
          "start" -> SSH.start_vm(hypervisor, vm_name)
          _ -> {:error, "Unknown action"}
        end

      send(parent, {:vm_action_result, result})
    end)

    {:noreply, assign(socket, :vm_busy, true)}
  end

  def handle_event("submit_xml", %{"xml" => xml, "action" => "validate"}, socket) do
    {:noreply, do_validate(socket, xml)}
  end

  def handle_event("submit_xml", %{"xml" => xml, "action" => "save"}, socket) do
    {:noreply, do_save(socket, xml)}
  end

  def handle_event("submit_xml", %{"xml" => xml}, socket) do
    {:noreply, do_save(socket, xml)}
  end

  # ── Messages ─────────────────────────────────────────────────────────────────

  @impl true
  def handle_info(:load_xml, socket) do
    parent = self()
    hv = socket.assigns.hypervisor
    name = socket.assigns.vm_name

    Task.start(fn ->
      result = SSH.fetch_vm_xml(hv, name)
      send(parent, {:xml_result, result})
    end)

    {:noreply, assign(socket, :xml_state, :loading)}
  end

  def handle_info(:load_display, socket) do
    parent = self()
    hv = socket.assigns.hypervisor
    name = socket.assigns.vm_name

    Task.start(fn ->
      result = SSH.fetch_vm_display(hv, name)
      send(parent, {:display_result, result})
    end)

    {:noreply, assign(socket, :display_state, :loading)}
  end

  def handle_info(:start_websockify, socket) do
    # Mint a token synchronously: we only need to know the VNC port, then
    # store {hypervisor, port} in ETS.  The actual SSH connection happens
    # lazily inside VncProxyHandler.init/1 when the browser's WebSocket
    # upgrade arrives.
    case socket.assigns.display_state do
      {:ok, display_url} ->
        case parse_vnc_port(display_url) do
          {:ok, vnc_port} ->
            token = :crypto.strong_rand_bytes(16) |> Base.url_encode64(padding: false)
            :ok = VncSessions.put(token, socket.assigns.hypervisor, vnc_port)
            {:noreply, assign(socket, :websockify_state, {:ok, token})}

          {:error, reason} ->
            {:noreply, assign(socket, :websockify_state, {:error, reason})}
        end

      {:error, reason} ->
        {:noreply,
         assign(socket, :websockify_state, {:error, "Display unavailable: #{reason}"})}

      :loading ->
        # Display hasn't arrived yet ... retry in 500 ms
        Process.send_after(self(), :start_websockify, 500)
        {:noreply, socket}
    end
  end

  def handle_info({:xml_result, {:ok, xml}}, socket) do
    stats = parse_vm_stats(xml)
    {:noreply, socket |> assign(:xml_state, {:ok, xml}) |> assign(:vm_stats, stats)}
  end

  def handle_info({:xml_result, {:error, reason}}, socket) do
    {:noreply, assign(socket, :xml_state, {:error, reason})}
  end

  def handle_info({:display_result, result}, socket) do
    {:noreply, assign(socket, :display_state, result)}
  end

  def handle_info(:load_vm_state, socket) do
    parent = self()
    hv = socket.assigns.hypervisor
    name = socket.assigns.vm_name

    Task.start(fn ->
      result = SSH.fetch_vm_list(hv)
      send(parent, {:vm_state_result, name, result})
    end)

    {:noreply, assign(socket, :vm_state, :loading)}
  end

  def handle_info({:vm_state_result, name, {:ok, vms}}, socket) do
    case Enum.find(vms, &(&1.name == name)) do
      nil -> {:noreply, assign(socket, :vm_state, {:error, "VM not in hypervisor list"})}
      vm -> {:noreply, assign(socket, :vm_state, {:ok, vm.css_class})}
    end
  end

  def handle_info({:vm_state_result, _name, {:error, reason}}, socket) do
    {:noreply, assign(socket, :vm_state, {:error, reason})}
  end

  def handle_info({:vm_action_result, {:ok, _msg}}, socket) do
    case socket.assigns.websockify_state do
      {:ok, token} -> VncSessions.delete(token)
      _ -> :ok
    end

    send(self(), :load_vm_state)
    send(self(), :load_display)

    {:noreply,
     socket
     |> assign(:vm_busy, false)
     |> assign(:vm_state, :loading)
     |> assign(:display_state, :loading)
     |> assign(:websockify_state, nil)}
  end

  def handle_info({:vm_action_result, {:error, reason}}, socket) do
    {:noreply,
     socket
     |> assign(:vm_busy, false)
     |> put_flash(:error, reason)}
  end

  def handle_info({:hypervisor_updated, hypervisor}, socket) do
    {:noreply, assign(socket, :hypervisor, hypervisor)}
  end

  def handle_info({:hypervisor_deleted, _}, socket) do
    {:noreply,
     socket
     |> put_flash(:info, "Hypervisor was deleted")
     |> push_navigate(to: ~p"/dashboard/hypervisors")}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  # ── Action helpers ───────────────────────────────────────────────────────────

  defp vm_state_color(state), do: Map.get(@vm_state_colors, state, "#9ca3af")

  defp do_validate(socket, xml) when byte_size(xml) == 0 do
    assign(socket, :validate_state, {:error, "XML cannot be empty"})
  end

  defp do_validate(socket, xml) do
    socket = assign(socket, validate_state: :running, save_state: :idle)

    result =
      case SSH.validate_vm_xml(socket.assigns.hypervisor, xml) do
        {:ok, :valid} -> {:ok, "Schema valid ... no errors found"}
        {:error, reason} -> {:error, reason}
      end

    assign(socket, :validate_state, result)
  end

  defp do_save(socket, xml) when byte_size(xml) == 0 do
    assign(socket, :save_state, {:error, "XML cannot be empty"})
  end

  defp do_save(socket, xml) do
    socket = assign(socket, save_state: :saving, validate_state: :idle)

    case SSH.define_vm_xml(socket.assigns.hypervisor, xml) do
      {:ok, msg} ->
        send(self(), :load_xml)
        assign(socket, :save_state, {:ok, msg})

      {:error, reason} ->
        assign(socket, :save_state, {:error, reason})
    end
  end

  # ── Parsing helpers ──────────────────────────────────────────────────────────

  # virsh domdisplay returns URIs like vnc://127.0.0.1:N where N is the VNC
  # *display number*, NOT the TCP port.  The VNC convention is:
  #   TCP port = 5900 + display_number
  # So display 0 → port 5900, display 4 → port 5904.
  # If N is already ≥ 5900 the caller explicitly set the port in the domain XML
  # (e.g. <graphics type="vnc" port="5900"/>), so we use it directly.
  defp parse_vnc_port("vnc://" <> rest) do
    case Regex.run(~r/:(\d+)$/, rest) do
      [_, port_str] ->
        display_or_port = String.to_integer(port_str)
        tcp_port = if display_or_port < 5900, do: 5900 + display_or_port, else: display_or_port
        {:ok, tcp_port}

      _ ->
        {:error, "Could not parse port from VNC URI: #{rest}"}
    end
  end

  defp parse_vnc_port("spice://" <> _) do
    {:error,
     "VM uses SPICE display only ... add a VNC <graphics> element to the domain XML to enable browser console"}
  end

  defp parse_vnc_port(uri) do
    {:error, "Unsupported display URI: #{uri}"}
  end

  defp parse_vm_stats(xml) do
    memory_kib =
      case Regex.run(~r/<memory[^>]*>(\d+)<\/memory>/, xml) do
        [_, kib] -> String.to_integer(kib)
        _ -> nil
      end

    vcpus =
      case Regex.run(~r/<vcpu[^>]*>(\d+)<\/vcpu>/, xml) do
        [_, n] -> String.to_integer(n)
        _ -> nil
      end

    # virsh dumpxml may use single or double quotes for attribute values depending
    # on version and whether --inactive is used, so every attribute match accepts
    # both quote styles with ["'].
    disk_count =
      Regex.scan(~r/<disk\b[^>]+device=["']disk["']/, xml)
      |> length()

    # Find every <interface ...>...</interface> block (dotall so . matches newlines),
    # then extract the <mac address="…"/> from inside it.  Only interfaces that
    # actually carry a MAC are counted ... other device types that happen to use
    # the <interface> tag won't match.
    macs =
      Regex.scan(~r/(?s)<interface\b[^>]*>.*?<\/interface>/, xml)
      |> Enum.flat_map(fn [block] ->
        case Regex.run(~r/<mac address=["']([^"']+)["']/, block) do
          [_, mac] -> [mac]
          _ -> []
        end
      end)

    %{
      memory_mb: if(memory_kib, do: div(memory_kib, 1024), else: nil),
      vcpus: vcpus,
      disk_count: disk_count,
      nics: macs
    }
  end

  defp format_memory(nil), do: "..."

  defp format_memory(mb) when mb >= 1024 do
    "#{Float.round(mb / 1024, 1)} GB"
  end

  defp format_memory(mb), do: "#{mb} MB"

  # noVNC is served from Phoenix's own static assets at /novnc/vnc.html.
  # The `path` param tells noVNC the WebSocket path relative to the current
  # host ... Phoenix's VncProxyPlug intercepts that path and proxies to VNC via
  # SSH, so the browser never needs a direct connection to the hypervisor.
  defp novnc_url(token) do
    "/novnc/vnc.html?path=vnc/ws/#{token}&autoconnect=true&resize=scale"
  end

end
