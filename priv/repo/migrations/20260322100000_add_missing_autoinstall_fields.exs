defmodule Metadata.Repo.Migrations.AddMissingAutoinstallFields do
  use Ecto.Migration

  def change do
    alter table(:configs) do
      add :kernel, :map
      add :kernel_crash_dumps, :map
      add :ubuntu_pro, :map
      add :ubuntu_advantage, :map
      add :apt, :map
      add :zdevs, {:array, :map}, default: []

      add :reporting, :map
      add :user_data, :map
    end
  end
end
