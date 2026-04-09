defmodule MetadataWeb.BareMetalLive.FormComponent do
  @moduledoc "Form component for creating and editing bare metal hosts."

  use MetadataWeb, :live_component

  alias Metadata.BareMetals
  alias Metadata.Models.BareMetal

  @impl true
  def update(%{bare_metal: bare_metal, action: :new} = assigns, socket) do
    changeset = BareMetal.create_changeset(bare_metal, %{})

    {:ok,
     socket
     |> assign(assigns)
     |> assign(:has_existing_password, false)
     |> assign_form(changeset)}
  end

  def update(%{bare_metal: bare_metal, action: :edit} = assigns, socket) do
    changeset = BareMetal.update_changeset(bare_metal, %{})

    {:ok,
     socket
     |> assign(assigns)
     |> assign(:has_existing_password, has_password?(bare_metal))
     |> assign_form(changeset)}
  end

  @impl true
  def handle_event("validate", %{"bare_metal" => params}, socket) do
    changeset =
      socket.assigns.bare_metal
      |> changeset_for_action(socket.assigns.action, params)
      |> Map.put(:action, :validate)

    {:noreply, assign_form(socket, changeset)}
  end

  def handle_event("save", %{"bare_metal" => params}, socket) do
    save_bare_metal(socket, socket.assigns.action, maybe_drop_empty_password(params))
  end

  # ---------------------------------------------------------------------------
  # Save helpers
  # ---------------------------------------------------------------------------

  defp save_bare_metal(socket, :new, params) do
    with {:ok, bare_metal} <- BareMetals.create_bare_metal(params) do
      notify_parent({:saved, bare_metal, "Bare metal host added"})
      {:noreply, push_patch(socket, to: socket.assigns.patch)}
    else
      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign_form(socket, changeset)}
    end
  end

  defp save_bare_metal(socket, :edit, params) do
    with {:ok, bare_metal} <- BareMetals.update_bare_metal(socket.assigns.bare_metal, params) do
      notify_parent({:saved, bare_metal, "Bare metal host updated"})
      {:noreply, push_patch(socket, to: socket.assigns.patch)}
    else
      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign_form(socket, changeset)}
    end
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  defp maybe_drop_empty_password(%{"bmc_password" => ""} = params),
    do: Map.delete(params, "bmc_password")

  defp maybe_drop_empty_password(params), do: params

  defp changeset_for_action(bare_metal, :new, params) do
    BareMetal.create_changeset(bare_metal, params)
  end

  defp changeset_for_action(bare_metal, :edit, params) do
    BareMetal.update_changeset(bare_metal, maybe_drop_empty_password(params))
  end

  defp has_password?(%{bmc_password: pw}) when is_binary(pw) and pw != "", do: true
  defp has_password?(_), do: false

  defp assign_form(socket, %Ecto.Changeset{} = changeset) do
    assign(socket, :form, to_form(changeset, as: "bare_metal"))
  end

  defp notify_parent(msg), do: send(self(), {__MODULE__, msg})

end
