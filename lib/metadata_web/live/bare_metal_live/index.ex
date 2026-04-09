defmodule MetadataWeb.BareMetalLive.Index do
  @moduledoc "LiveView for listing and managing bare metal hosts."

  use MetadataWeb, :live_view

  alias Metadata.BareMetals
  alias Metadata.Models.BareMetal

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Metadata.PubSub, "bare_metals")
    end

    {:ok, assign(socket, :bare_metals, list_bare_metals())}
  end

  @impl true
  def handle_params(params, _url, socket) do
    {:noreply, apply_action(socket, socket.assigns.live_action, params)}
  end

  defp apply_action(socket, :index, _params) do
    socket
    |> assign(:page_title, "Bare Metal")
    |> assign(:bare_metal, nil)
  end

  defp apply_action(socket, :new, _params) do
    socket
    |> assign(:page_title, "New Bare Metal Host")
    |> assign(:bare_metal, %BareMetal{})
  end

  defp apply_action(socket, :edit, %{"mac" => mac}) do
    case BareMetals.get_bare_metal(mac) do
      %BareMetal{} = bare_metal ->
        socket
        |> assign(:page_title, "Edit Bare Metal Host")
        |> assign(:bare_metal, bare_metal)

      nil ->
        socket
        |> put_flash(:error, "Bare metal host not found")
        |> push_navigate(to: ~p"/dashboard/bare-metals")
    end
  end

  # ---------------------------------------------------------------------------
  # Events
  # ---------------------------------------------------------------------------

  @impl true
  def handle_event("delete", %{"mac" => mac}, socket) do
    case BareMetals.get_bare_metal(mac) do
      %BareMetal{} = bare_metal ->
        {:ok, _} = BareMetals.delete_bare_metal(bare_metal)

        {:noreply,
         socket
         |> put_flash(:info, "Bare metal host deleted")
         |> assign(:bare_metals, list_bare_metals())}

      nil ->
        {:noreply, put_flash(socket, :error, "Bare metal host not found")}
    end
  end

  # ---------------------------------------------------------------------------
  # Info
  # ---------------------------------------------------------------------------

  @impl true
  def handle_info({MetadataWeb.BareMetalLive.FormComponent, {:saved, _bare_metal, flash_msg}}, socket) do
    {:noreply,
     socket
     |> put_flash(:info, flash_msg)
     |> push_patch(to: ~p"/dashboard/bare-metals")
     |> assign(:bare_metals, list_bare_metals())}
  end

  def handle_info({event, _}, socket)
      when event in [:bare_metal_created, :bare_metal_updated, :bare_metal_deleted] do
    {:noreply, assign(socket, :bare_metals, list_bare_metals())}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  # ---------------------------------------------------------------------------
  # Private helpers
  # ---------------------------------------------------------------------------

  defp list_bare_metals, do: BareMetals.list_bare_metals()

end
