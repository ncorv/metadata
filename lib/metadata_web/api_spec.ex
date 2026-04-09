defmodule MetadataWeb.ApiSpec do
  alias OpenApiSpex.{Info, OpenApi, Paths, Server}

  @behaviour OpenApi

  @impl OpenApi
  def spec do
    %OpenApi{
      info: %Info{
        title: "Metadata Provisioning API",
        version: "1.0.0",
        description: "Bare-metal provisioning service ... PXE boot, cloud-init, lifecycle management"
      },
      servers: [
        %Server{url: "/"}
      ],
      paths: Paths.from_router(MetadataWeb.Router)
    }
    |> OpenApiSpex.resolve_schema_modules()
  end
end
