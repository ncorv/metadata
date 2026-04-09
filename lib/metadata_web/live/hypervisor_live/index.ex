defmodule MetadataWeb.HypervisorLive.Index do
  @moduledoc "LiveView for listing and managing hypervisor hosts."

  use MetadataWeb, :live_view

  alias Metadata.Hypervisors
  alias Metadata.Models.Hypervisor

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Metadata.PubSub, "hypervisors")
    end

    {:ok, assign(socket, :hypervisors, list_hypervisors())}
  end

  @impl true
  def handle_params(params, _url, socket) do
    {:noreply, apply_action(socket, socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :index, _params) do
    socket
    |> assign(:page_title, "Hypervisors")
    |> assign(:hypervisor, nil)
  end

  defp apply_action(socket, :new, _params) do
    socket
    |> assign(:page_title, "New Hypervisor")
    |> assign(:hypervisor, %Hypervisor{})
  end

  defp apply_action(socket, :edit, %{"mac" => mac}) do
    case Hypervisors.get_hypervisor(mac) do
      %Hypervisor{} = hypervisor ->
        socket
        |> assign(:page_title, "Edit Hypervisor")
        |> assign(:hypervisor, hypervisor)

      nil ->
        socket
        |> put_flash(:error, "Hypervisor not found")
        |> push_navigate(to: ~p"/dashboard/hypervisors")
    end
  end

  # ---------------------------------------------------------------------------
  # Events
  # ---------------------------------------------------------------------------

  @impl true
  def handle_event("delete", %{"mac" => mac}, socket) do
    case Hypervisors.get_hypervisor(mac) do
      %Hypervisor{} = hypervisor ->
        {:ok, _} = Hypervisors.delete_hypervisor(hypervisor)

        {:noreply,
         socket
         |> put_flash(:info, "Hypervisor deleted")
         |> assign(:hypervisors, list_hypervisors())}

      nil ->
        {:noreply, put_flash(socket, :error, "Hypervisor not found")}
    end
  end

  # ---------------------------------------------------------------------------
  # Info
  # ---------------------------------------------------------------------------

  @impl true
  def handle_info({MetadataWeb.HypervisorLive.FormComponent, {:saved, _hypervisor, flash_msg}}, socket) do
    {:noreply,
     socket
     |> put_flash(:info, flash_msg)
     |> push_patch(to: ~p"/dashboard/hypervisors")
     |> assign(:hypervisors, list_hypervisors())}
  end

  def handle_info({event, _}, socket)
      when event in [:hypervisor_created, :hypervisor_updated, :hypervisor_deleted] do
    {:noreply, assign(socket, :hypervisors, list_hypervisors())}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  # ---------------------------------------------------------------------------
  # Private helpers
  # ---------------------------------------------------------------------------

  defp list_hypervisors, do: Hypervisors.list_hypervisors()

end
