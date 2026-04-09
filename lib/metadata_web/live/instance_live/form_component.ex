defmodule MetadataWeb.InstanceLive.FormComponent do
  use MetadataWeb, :live_component

  alias Metadata.Instances
  alias Metadata.Models.Instance

  @distros ["ubuntu", "debian", "fedora", "centos", "rocky", "alma", "arch"]

  @impl true
  def update(%{instance: instance} = assigns, socket) do
    changeset = Instance.changeset(instance, %{})

    {:ok,
     socket
     |> assign(assigns)
     |> assign(:distros, @distros)
     |> assign_form(changeset)}
  end


  @impl true
  def handle_event("validate", %{"instance" => params}, socket) do
    changeset =
      socket.assigns.instance
      |> Instance.changeset(params)
      |> Map.put(:action, :validate)

    {:noreply, assign_form(socket, changeset)}
  end

  def handle_event("save", %{"instance" => params}, socket) do
    save_instance(socket, socket.assigns.action, normalize_params(params))
  end

  # Strip separators from the MAC before it reaches the changeset so the
  # foreign-key lookup and unique constraint see the canonical bare form.
  defp normalize_params(%{"config_mac" => mac} = params) when is_binary(mac) do
    normalized = mac |> String.downcase() |> String.replace(~r/[:\-.]/, "")
    Map.put(params, "config_mac", normalized)
  end
  defp normalize_params(params), do: params

  defp save_instance(socket, :new, params) do
    case Instances.create_instance(params) do
      {:ok, instance} ->
        notify_parent({:saved, instance})

        {:noreply,
         socket
         |> put_flash(:info, "Instance created")
         |> push_patch(to: socket.assigns.patch)}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign_form(socket, changeset)}
    end
  end

  defp save_instance(socket, :edit, params) do
    case Instances.update_instance(socket.assigns.instance, params) do
      {:ok, instance} ->
        notify_parent({:saved, instance})

        {:noreply,
         socket
         |> put_flash(:info, "Instance updated")
         |> push_patch(to: socket.assigns.patch)}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign_form(socket, changeset)}
    end
  end

  defp assign_form(socket, %Ecto.Changeset{} = changeset) do
    assign(socket, :form, to_form(changeset, as: "instance"))
  end

  defp notify_parent(msg), do: send(self(), {__MODULE__, msg})

end
