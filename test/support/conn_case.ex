defmodule MetadataWeb.ConnCase do
  @moduledoc false

  use ExUnit.CaseTemplate

  using do
    quote do
      import Plug.Conn
      import Phoenix.ConnTest
      import Phoenix.LiveViewTest
      import MetadataWeb.ConnCase

      @endpoint MetadataWeb.Endpoint

      # Verified routes helper
      use Phoenix.VerifiedRoutes,
        endpoint: MetadataWeb.Endpoint,
        router: MetadataWeb.Router,
        statics: MetadataWeb.static_paths()
    end
  end

  setup tags do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(Metadata.Repo, shared: not tags[:async])
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
    {:ok, conn: Phoenix.ConnTest.build_conn()}
  end
end
