defmodule MetadataWeb.Router do
  use Phoenix.Router

  import Phoenix.LiveView.Router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {MetadataWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  pipeline :api do
    plug :accepts, ["json"]
    plug MetadataWeb.RequestLogger
    plug OpenApiSpex.Plug.PutApiSpec, module: MetadataWeb.ApiSpec
  end

  pipeline :boot do
    plug :accepts, ["json", "html"]
    plug MetadataWeb.RequestLogger
    plug OpenApiSpex.Plug.PutApiSpec, module: MetadataWeb.ApiSpec
  end

  pipeline :raw do
    plug MetadataWeb.RequestLogger
  end

  # -- Dashboard (LiveView) --
  scope "/dashboard", MetadataWeb do
    pipe_through :browser

    live "/", DashboardLive.Index, :index

    live "/instances", InstanceLive.Index, :index
    live "/instances/new", InstanceLive.Index, :new
    live "/instances/:mac/edit", InstanceLive.Index, :edit
    live "/instances/:mac", InstanceLive.Show, :show

    live "/configs", ConfigLive.Index, :index
    live "/configs/new", ConfigLive.Index, :new
    live "/configs/:mac/edit", ConfigLive.Index, :edit
    live "/configs/:mac", ConfigLive.Show, :show

    live "/hypervisors", HypervisorLive.Index, :index
    live "/hypervisors/new", HypervisorLive.Index, :new
    live "/hypervisors/:mac/edit", HypervisorLive.Index, :edit
    live "/hypervisors/:mac", HypervisorLive.Show, :show
    live "/hypervisors/:mac/vms/:name", HypervisorLive.VM, :show

    live "/provisioning", DashboardLive.Provisioning, :index

    live "/bare-metals", BareMetalLive.Index, :index
    live "/bare-metals/new", BareMetalLive.Index, :new
    live "/bare-metals/:mac/edit", BareMetalLive.Index, :edit
    live "/bare-metals/:mac", BareMetalLive.Show, :show
  end

  # -- JSON API (documented in Swagger) --
  scope "/api", MetadataWeb do
    pipe_through :api

    resources "/configs", ConfigController, only: [:index, :create, :show, :update, :delete], param: "mac"
    resources "/instances", InstanceController, only: [:index, :show, :update, :delete], param: "mac"
  end

  # -- boot callbacks (JSON, documented in Swagger) --
  scope "/boot", MetadataWeb do
    pipe_through :boot

    get    "/splash",      BootController, :splash
    get    "/ipxe",       BootController, :ipxe
    get    "/config",     BootController, :config
    post   "/provisioned", BootController, :provisioned
    post   "/deployed",   BootController, :deployed
    post   "/progress",   BootController, :progress
    post   "/reset",      BootController, :reset
    post   "/error",      BootController, :error
    get    "/gate",       BootController, :gate
    post   "/hold",       BootController, :hold
    post   "/resume",     BootController, :resume
  end

  # -- cloud-init endpoints (plain text / YAML, not in Swagger) --
  scope "/configs", MetadataWeb do
    pipe_through :raw

    get "/:mac/meta-data",       CloudInitController, :meta_data
    get "/:mac/vendor-data",     CloudInitController, :vendor_data
    get "/:mac/network-config",  CloudInitController, :network_config
  end

  # -- boot file endpoints (binary/gzip/SSE/YAML, documented in Swagger under boot-files tag) --
  scope "/boot", MetadataWeb do
    pipe_through :raw

    get "/stream",                BootFilesController, :stream
    get "/userdata",              BootFilesController, :userdata
    get "/metadata.apkovl.tar.gz", BootFilesController, :apkovl
    get "/modloop",               BootFilesController, :modloop
    get "/vmlinuz-lts",           BootFilesController, :kernel
    get "/initramfs-lts",         BootFilesController, :initrd
  end

  # -- BMC KVM asset proxy (viewer pages + JS / CSS / images) --
  scope "/bmc/kvm-assets", MetadataWeb do
    pipe_through :raw

    get "/:token/viewer.html", BmcKvmAssetsController, :viewer
    get "/:token/bootstrap", BmcKvmAssetsController, :bootstrap
    get "/:token/*path", BmcKvmAssetsController, :asset
  end

  # -- BMC KVM API proxy (ASRock /api/* calls with QSESSIONID + CSRF) --
  scope "/bmc/kvm-api", MetadataWeb do
    pipe_through :raw

    get "/:token/*path", BmcKvmAssetsController, :api_proxy
    post "/:token/*path", BmcKvmAssetsController, :api_proxy
  end

  # -- BMC KVM tokenless asset fallback --
  # AMI H5Viewer fetches template/library files via hardcoded absolute paths
  # (e.g. /app/templates/layouts/main.html) that land here without a token.
  # We recover the token from the Referer header (set by the browser to the
  # viewer iframe URL) and proxy the asset from the correct BMC session.
  scope "/", MetadataWeb do
    pipe_through :raw

    get "/app/*path", BmcKvmAssetsController, :tokenless_asset
    get "/libs/*path", BmcKvmAssetsController, :tokenless_asset
    get "/img/*path", BmcKvmAssetsController, :tokenless_asset
    get "/fonts/*path", BmcKvmAssetsController, :tokenless_asset
  end

  # -- Swagger UI --
  scope "/api" do
    pipe_through :api
    get "/openapi", OpenApiSpex.Plug.RenderSpec, []
  end

  scope "/" do
    get "/swaggerui", OpenApiSpex.Plug.SwaggerUI, path: "/api/openapi"
  end
end
