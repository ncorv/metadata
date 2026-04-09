defmodule Metadata.Instances do
  @moduledoc "Context module for Instance CRUD and status transitions."

  alias Metadata.Repo
  alias Metadata.Models.{Config, Instance}

  @spec list_instances() :: [Instance.t()]
  def list_instances do
    Repo.all(Instance)
  end

  @spec get_instance(String.t()) :: Instance.t() | nil
  def get_instance(mac) do
    mac = Config.do_normalize_mac(mac)
    Repo.get_by(Instance, config_mac: mac)
  end

  @spec create_instance(map()) :: {:ok, Instance.t()} | {:error, Ecto.Changeset.t()}
  def create_instance(attrs) do
    result =
      %Instance{}
      |> Instance.changeset(attrs)
      |> Repo.insert()

    with {:ok, instance} <- result do
      broadcast_change(:instance_created, instance)
      {:ok, instance}
    end
  end

  @spec update_instance(Instance.t(), map()) :: {:ok, Instance.t()} | {:error, Ecto.Changeset.t()}
  def update_instance(%Instance{} = instance, attrs) do
    result =
      instance
      |> Instance.changeset(attrs)
      |> Repo.update()

    with {:ok, instance} <- result do
      broadcast_change(:instance_updated, instance)
      {:ok, instance}
    end
  end

  @spec delete_instance(Instance.t()) :: {:ok, Instance.t()} | {:error, Ecto.Changeset.t()}
  def delete_instance(%Instance{} = instance) do
    result = Repo.delete(instance)

    with {:ok, instance} <- result do
      broadcast_change(:instance_deleted, instance)
      {:ok, instance}
    end
  end

  @doc "Transition instance to 'provisioned' "
  @spec mark_provisioned(String.t()) :: {:ok, Instance.t()} | {:error, :not_found} | {:error, Ecto.Changeset.t()}
  def mark_provisioned(mac) do
    transition_status(mac, "provisioned")
  end

  @doc "Transition instance to 'deployed' cloud-init completed on target OS."
  @spec mark_deployed(String.t()) :: {:ok, Instance.t()} | {:error, :not_found} | {:error, Ecto.Changeset.t()}
  def mark_deployed(mac) do
    transition_status(mac, "deployed")
  end

  @doc "Transition instance to 'error' ... provisioning script exhausted retries."
  @spec mark_error(String.t()) :: {:ok, Instance.t()} | {:error, :not_found} | {:error, Ecto.Changeset.t()}
  def mark_error(mac) do
    transition_status(mac, "error")
  end

  @doc """
  Reset instance to 'created' for re-provisioning.
  Flushes all DHCP/TFTP/HTTP history for this MAC and kills any active
  provision tracker so the next PXE boot starts a clean cycle.
  """
  @spec reset_instance(String.t()) :: {:ok, Instance.t()} | {:error, :not_found} | {:error, Ecto.Changeset.t()}
  def reset_instance(mac) do
    case get_instance(mac) do
      nil ->
        {:error, :not_found}

      instance ->
        changeset = Instance.status_changeset(instance, %{status: "created", provision_stage: nil})
        case Repo.update(changeset) do
          {:ok, updated} ->
            normalized = Config.do_normalize_mac(mac)

            # flush history buffers for this MAC
            Metadata.Provision.clear_history(mac)

            # kill existing tracker if running (it holds stale stage state)
            case Metadata.Provision.Tracker.lookup(normalized) do
              pid when is_pid(pid) ->
                DynamicSupervisor.terminate_child(
                  Metadata.Provision.TrackerSupervisor,
                  pid
                )

              nil ->
                :ok
            end

            broadcast_change(:instance_reset, updated)
            {:ok, updated}

          error ->
            error
        end
    end
  end

  @doc """
  Update the provisioning script's progress. The script owns this column ...
  it writes whatever stage it's at, with validation against valid stages.
  """
  @spec update_provision_stage(String.t(), String.t()) :: {:ok, Instance.t()} | {:error, :not_found} | {:error, Ecto.Changeset.t()}
  def update_provision_stage(mac, stage) do
    case get_instance(mac) do
      nil -> {:error, :not_found}
      instance ->
        result =
          instance
          |> Instance.status_changeset(%{provision_stage: stage})
          |> Repo.update()

        with {:ok, updated} <- result do
          broadcast_change(:instance_updated, updated)
          {:ok, updated}
        end
    end
  end

  defp transition_status(mac, status) do
    case get_instance(mac) do
      nil      -> {:error, :not_found}
      instance ->
        result =
          instance
          |> Instance.status_changeset(%{status: status})
          |> Repo.update()

        with {:ok, updated} <- result do
          broadcast_change(:instance_status_changed, updated)
          {:ok, updated}
        end
    end
  end

  defp broadcast_change(event, instance) do
    Phoenix.PubSub.broadcast(Metadata.PubSub, "instances", {event, instance})
    Phoenix.PubSub.broadcast(Metadata.PubSub, "instance:#{instance.config_mac}", {event, instance})
  end
end
