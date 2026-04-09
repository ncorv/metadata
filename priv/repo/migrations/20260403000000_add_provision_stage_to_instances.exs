defmodule Metadata.Repo.Migrations.AddProvisionStageToInstances do
  use Ecto.Migration

  def change do
    alter table(:instances) do
      add :provision_stage, :string, null: true
    end
  end
end
