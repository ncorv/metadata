defmodule Metadata.Repo.Migrations.AddStatusToInstances do
  use Ecto.Migration

  def up do
    alter table(:instances) do
      add :status, :string, default: "created", null: false
    end

    # migrate existing data: provisioned=true → "provisioned", false → "created"
    execute "UPDATE instances SET status = 'provisioned' WHERE provisioned = true"
    execute "UPDATE instances SET status = 'created' WHERE provisioned = false"

    alter table(:instances) do
      remove :provisioned
    end
  end

  def down do
    alter table(:instances) do
      add :provisioned, :boolean, default: false, null: false
    end

    execute "UPDATE instances SET provisioned = true WHERE status != 'created'"

    alter table(:instances) do
      remove :status
    end
  end
end
