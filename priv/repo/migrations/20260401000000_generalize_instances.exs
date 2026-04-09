defmodule Metadata.Repo.Migrations.GeneralizeInstances do
  use Ecto.Migration

  def up do
    # replace ubuntu_version with distro
    alter table(:instances) do
      add :distro, :string
      remove :ubuntu_version
    end
  end

  def down do
    alter table(:instances) do
      add :ubuntu_version, :string
      remove :distro
    end
  end
end
