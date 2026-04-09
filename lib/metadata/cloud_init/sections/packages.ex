defmodule Metadata.CloudInit.Sections.Packages do
  @moduledoc "Cloud-init packages and package flags section."

  defstruct packages: [], package_update: nil, package_upgrade: nil, package_reboot_if_required: nil

  def from_config(config) do
    %__MODULE__{
      packages: config.packages || [],
      package_update: config.package_update,
      package_upgrade: config.package_upgrade,
      package_reboot_if_required: config.package_reboot_if_required
    }
  end

  defimpl Metadata.CloudInit.Section do
    def to_yaml(s) do
      pkg_section =
        case s.packages do
          list when is_list(list) and list != [] ->
            lines = Enum.map(list, &"  - #{&1}")
            Enum.join(["packages:" | lines], "\n")
          _ ->
            nil
        end

      flag_lines =
        [
          if(s.package_update == true, do: "package_update: true"),
          if(s.package_upgrade == true, do: "package_upgrade: true"),
          if(s.package_reboot_if_required == true, do: "package_reboot_if_required: true")
        ]
        |> Enum.reject(&is_nil/1)

      flags = if flag_lines == [], do: nil, else: Enum.join(flag_lines, "\n")

      [pkg_section, flags]
      |> Enum.reject(&is_nil/1)
      |> case do
        [] -> nil
        parts -> Enum.join(parts, "\n")
      end
    end
  end
end
