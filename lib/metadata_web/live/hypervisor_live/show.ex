defmodule MetadataWeb.HypervisorLive.Show do
  @moduledoc "LiveView for the hypervisor detail page, including live VM management."

  use MetadataWeb, :live_view

  alias Metadata.Hypervisors
  alias Metadata.Hypervisor.SSH
  alias Metadata.Models.Hypervisor

  @vm_state_colors %{
    "running" => "#22c55e",
    "stopped" => "#9ca3af",
    "paused" => "#f59e0b",
    "suspended" => "#8b5cf6",
    "crashed" => "#ef4444",
    "error" => "#ef4444"
  }

  @impl true
  def mount(%{"mac" => mac}, _session, socket) do
    hypervisor = Hypervisors.get_hypervisor(mac)

    if hypervisor do
      normalized = Hypervisor.do_normalize_mac(mac)

      if connected?(socket) do
        Phoenix.PubSub.subscribe(Metadata.PubSub, "hypervisor:#{normalized}")
        send(self(), :load_vms)
      end

      {:ok,
       socket
       |> assign(:page_title, "Hypervisor #{normalized}")
       |> assign(:mac, normalized)
       |> assign(:hypervisor, hypervisor)
       |> assign(:vm_list, :loading)
       |> assign(:vm_busy, MapSet.new())}
    else
      {:ok,
       socket
       |> put_flash(:error, "Hypervisor not found")
       |> push_navigate(to: ~p"/dashboard/hypervisors")}
    end
  end

  @impl true
  def handle_event("delete", _, socket) do
    {:ok, _} = Hypervisors.delete_hypervisor(socket.assigns.hypervisor)

    {:noreply,
     socket
     |> put_flash(:info, "Hypervisor deleted")
     |> push_navigate(to: ~p"/dashboard/hypervisors")}
  end

  def handle_event("refresh_vms", _, socket) do
    send(self(), :load_vms)
    {:noreply, assign(socket, :vm_list, :loading)}
  end

  def handle_event("vm_action", %{"vm" => vm_name, "action" => action}, socket) do
    parent = self()
    hypervisor = socket.assigns.hypervisor
    busy = MapSet.put(socket.assigns.vm_busy, vm_name)

    Task.start(fn ->
      result =
        case action do
          "shutdown" -> SSH.shutdown_vm(hypervisor, vm_name)
          "force_off" -> SSH.destroy_vm(hypervisor, vm_name)
          "restart" -> SSH.reboot_vm(hypervisor, vm_name)
          "start" -> SSH.start_vm(hypervisor, vm_name)
          _ -> {:error, "Unknown action"}
        end

      send(parent, {:vm_action_result, vm_name, result})
    end)

    {:noreply, assign(socket, :vm_busy, busy)}
  end

  @impl true
  def handle_info(:load_vms, socket) do
    parent = self()
    hypervisor = socket.assigns.hypervisor

    Task.start(fn ->
      result = SSH.fetch_vm_list(hypervisor)
      send(parent, {:vm_list_result, result})
    end)

    {:noreply, socket}
  end

  def handle_info({:vm_list_result, {:ok, vms}}, socket) do
    {:noreply, assign(socket, :vm_list, {:ok, vms})}
  end

  def handle_info({:vm_list_result, {:error, reason}}, socket) do
    {:noreply, assign(socket, :vm_list, {:error, reason})}
  end

  def handle_info({:vm_action_result, vm_name, {:ok, _msg}}, socket) do
    busy = MapSet.delete(socket.assigns.vm_busy, vm_name)
    send(self(), :load_vms)

    {:noreply,
     socket
     |> assign(:vm_busy, busy)
     |> assign(:vm_list, :loading)}
  end

  def handle_info({:vm_action_result, vm_name, {:error, reason}}, socket) do
    busy = MapSet.delete(socket.assigns.vm_busy, vm_name)

    {:noreply,
     socket
     |> assign(:vm_busy, busy)
     |> put_flash(:error, "#{vm_name}: #{reason}")}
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

  defp vm_state_color(state), do: Map.get(@vm_state_colors, state, "#9ca3af")
end
