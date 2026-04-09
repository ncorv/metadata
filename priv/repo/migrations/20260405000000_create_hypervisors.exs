defmodule Metadata.Repo.Migrations.CreateHypervisors do
  use Ecto.Migration

  def change do
    create table(:hypervisors, primary_key: false) do
      add :mac, :string, primary_key: true, null: false
      add :label, :string
      add :ip_address, :string, null: false
      add :ssh_username, :string, null: false
      add :ssh_private_key, :binary, null: false

      timestamps(type: :utc_datetime)
    end
  end
end
