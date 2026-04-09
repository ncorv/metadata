defmodule Metadata.Repo.Migrations.DropDeadUserDataColumn do
  use Ecto.Migration

  def up do
    if column_exists?(:configs, :user_data) do
      alter table(:configs) do
        remove :user_data, :map
      end
    end
  end

  def down do
    unless column_exists?(:configs, :user_data) do
      alter table(:configs) do
        add :user_data, :map
      end
    end
  end

  defp column_exists?(table, column) do
    repo = Ecto.Migration.repo()
    {:ok, result} = Ecto.Adapters.SQL.query(
      repo,
      "SELECT 1 FROM information_schema.columns WHERE table_name = $1 AND column_name = $2",
      [to_string(table), to_string(column)]
    )
    result.num_rows > 0
  end
end
