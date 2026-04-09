ExUnit.start()

if Process.whereis(Metadata.Repo) do
  Ecto.Adapters.SQL.Sandbox.mode(Metadata.Repo, :manual)
end
