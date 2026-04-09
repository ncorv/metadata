defmodule Metadata.CloudInit do
  @moduledoc """
  Renders cloud-init #cloud-config YAML from a preloaded Config.

  Each logical section of the cloud-config is handled by a struct implementing
  the `Metadata.CloudInit.Section` protocol. Sections own their own YAML
  rendering, so adding a new cloud-init module means adding a new section
  struct + protocol implementation without touching this orchestrator.
  """

  alias Metadata.Models.Config
  alias Metadata.CloudInit.Section

  alias Metadata.CloudInit.Sections.{
    System,
    Users,
    Groups,
    Ssh,
    Chpasswd,
    Packages,
    WriteFiles,
    Ntp,
    Apt,
    ResolvConf,
    Storage,
    Swap,
    Growpart,
    Execution
  }

  @doc "Renders #cloud-config YAML from a preloaded Config struct."
  @spec render(Config.t(), binary(), binary()) :: String.t()
  def render(%Config{} = config, mac, metadata_url) do
    sections = [
      System.from_config(config),
      Users.from_config(config),
      Groups.from_config(config),
      Ssh.from_config(config),
      Chpasswd.from_config(config),
      Packages.from_config(config),
      WriteFiles.from_config(config),
      Ntp.from_config(config),
      Apt.from_config(config),
      ResolvConf.from_config(config),
      Storage.from_config(config),
      Swap.from_config(config),
      Growpart.from_config(config),
      Execution.from_config(config, mac, metadata_url)
    ]

    rendered =
      sections
      |> Enum.map(&Section.to_yaml/1)
      |> Enum.reject(&is_nil/1)

    (["#cloud-config" | rendered])
    |> Enum.join("\n")
    |> Kernel.<>("\n")
  end
end
