defmodule Metadata.Repo.Migrations.AddProvisionedToUbuntuInstalls do
  use Ecto.Migration

  def change do
    alter table(:ubuntu_installs) do
      add :provisioned, :boolean, default: false, null: false
    end
  end
end
