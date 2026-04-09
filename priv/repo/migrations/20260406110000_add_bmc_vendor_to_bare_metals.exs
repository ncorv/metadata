defmodule Metadata.Repo.Migrations.AddBmcVendorToBareMetals do
  @moduledoc "Add bmc_vendor field to bare_metals table."

  use Ecto.Migration

  def change do
    alter table(:bare_metals) do
      add :bmc_vendor, :string
    end
  end
end
