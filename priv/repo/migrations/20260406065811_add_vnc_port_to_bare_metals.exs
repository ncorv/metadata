defmodule Metadata.Repo.Migrations.AddVncPortToBareMetals do
  use Ecto.Migration

  def change do
    alter table(:bare_metals) do
      add :vnc_port, :integer, default: 5900, null: false
    end
  end
end
