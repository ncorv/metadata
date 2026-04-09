defmodule MetadataWeb.HypervisorLive.FormComponent do
  @moduledoc "Form component for creating and editing hypervisor hosts."

  use MetadataWeb, :live_component

  alias Metadata.Hypervisors
  alias Metadata.Models.Hypervisor

  @impl true
  def update(%{hypervisor: hypervisor, action: :new} = assigns, socket) do
    changeset = Hypervisor.create_changeset(hypervisor, %{})

    {:ok,
     socket
     |> assign(assigns)
     |> assign(:has_existing_key, false)
     |> assign_form(changeset)}
  end

  def update(%{hypervisor: hypervisor, action: :edit} = assigns, socket) do
    changeset = Hypervisor.update_changeset(hypervisor, %{})

    {:ok,
     socket
     |> assign(assigns)
     |> assign(:has_existing_key, has_key?(hypervisor))
     |> assign_form(changeset)}
  end

  @impl true
  def handle_event("validate", %{"hypervisor" => params}, socket) do
    changeset =
      socket.assigns.hypervisor
      |> changeset_for_action(socket.assigns.action, params)
      |> Map.put(:action, :validate)

    {:noreply, assign_form(socket, changeset)}
  end

  def handle_event("save", %{"hypervisor" => params}, socket) do
    save_hypervisor(socket, socket.assigns.action, maybe_drop_empty_key(params))
  end

  # ---------------------------------------------------------------------------
  # Save helpers
  # ---------------------------------------------------------------------------

  defp save_hypervisor(socket, :new, params) do
    with {:ok, hypervisor} <- Hypervisors.create_hypervisor(params) do
      notify_parent({:saved, hypervisor, "Hypervisor added"})
      {:noreply, push_patch(socket, to: socket.assigns.patch)}
    else
      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign_form(socket, changeset)}
    end
  end

  defp save_hypervisor(socket, :edit, params) do
    with {:ok, hypervisor} <- Hypervisors.update_hypervisor(socket.assigns.hypervisor, params) do
      notify_parent({:saved, hypervisor, "Hypervisor updated"})
      {:noreply, push_patch(socket, to: socket.assigns.patch)}
    else
      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign_form(socket, changeset)}
    end
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  # On edit, if the user left the key field blank, don't include it in the
  # params ... this preserves the existing encrypted key in the database.
  defp maybe_drop_empty_key(%{"ssh_private_key" => ""} = params), do: Map.delete(params, "ssh_private_key")
  defp maybe_drop_empty_key(params), do: params

  defp changeset_for_action(hypervisor, :new, params) do
    Hypervisor.create_changeset(hypervisor, params)
  end

  defp changeset_for_action(hypervisor, :edit, params) do
    Hypervisor.update_changeset(hypervisor, maybe_drop_empty_key(params))
  end

  defp has_key?(%{ssh_private_key: key}) when is_binary(key) and key != "", do: true
  defp has_key?(_), do: false

  defp assign_form(socket, %Ecto.Changeset{} = changeset) do
    assign(socket, :form, to_form(changeset, as: "hypervisor"))
  end

  defp notify_parent(msg), do: send(self(), {__MODULE__, msg})
end
