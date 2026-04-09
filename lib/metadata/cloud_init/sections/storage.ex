defmodule Metadata.CloudInit.Sections.Storage do
  @moduledoc "Cloud-init storage section: device_aliases, disk_setup, fs_setup, mounts, mount_default_fields."

  defstruct device_aliases: %{}, disk_setups: [], fs_setups: [], mount_entries: [], mount_default_fields: []

  def from_config(config) do
    %__MODULE__{
      device_aliases: config.device_aliases || %{},
      disk_setups: config.disk_setups || [],
      fs_setups: config.fs_setups || [],
      mount_entries: config.mount_entries || [],
      mount_default_fields: config.mount_default_fields || []
    }
  end

  defimpl Metadata.CloudInit.Section do
    def to_yaml(s) do
      parts =
        [
          device_aliases(s.device_aliases),
          disk_setup(s.disk_setups),
          fs_setup(s.fs_setups),
          mounts(s.mount_entries),
          mount_default_fields(s.mount_default_fields)
        ]
        |> Enum.reject(&is_nil/1)

      if parts == [], do: nil, else: Enum.join(parts, "\n")
    end

    defp device_aliases(aliases) when is_map(aliases) and map_size(aliases) > 0 do
      lines = Enum.map(aliases, fn {k, v} -> "  #{k}: #{v}" end)
      Enum.join(["device_aliases:" | lines], "\n")
    end
    defp device_aliases(_), do: nil

    defp disk_setup(disks) when is_list(disks) and disks != [] do
      entries =
        Enum.map(disks, fn d ->
          [
            "  #{d.device}:",
            "    table_type: #{d.table_type}",
            if(d.layout, do: "    layout: #{Jason.encode!(d.layout)}"),
            if(d.overwrite, do: "    overwrite: true")
          ]
          |> Enum.reject(&is_nil/1)
          |> Enum.join("\n")
        end)

      Enum.join(["disk_setup:" | entries], "\n")
    end
    defp disk_setup(_), do: nil

    defp fs_setup(setups) when is_list(setups) and setups != [] do
      entries =
        Enum.map(setups, fn f ->
          [
            "  -",
            yaml_field("    label: ~s", f.label),
            yaml_field("    filesystem: ~s", f.filesystem),
            yaml_field("    device: ~s", f.device),
            yaml_field("    partition: ~s", f.partition),
            if(f.overwrite, do: "    overwrite: true"),
            yaml_field("    replace_fs: ~s", f.replace_fs),
            yaml_list_block("    extra_opts:", "      - ~s", f.extra_opts),
            yaml_field("    cmd: ~s", f.cmd)
          ]
          |> List.flatten()
          |> Enum.reject(&is_nil/1)
          |> Enum.join("\n")
        end)

      Enum.join(["fs_setup:" | entries], "\n")
    end
    defp fs_setup(_), do: nil

    defp mounts(entries) when is_list(entries) and entries != [] do
      rows =
        Enum.map(entries, fn m ->
          fields =
            [m.device, m.mountpoint, m.filesystem, m.options, m.dump, m.passno]
            |> Enum.reject(&is_nil/1)

          "  - [#{Enum.join(fields, ", ")}]"
        end)

      Enum.join(["mounts:" | rows], "\n")
    end
    defp mounts(_), do: nil

    defp mount_default_fields(fields) when is_list(fields) and fields != [] do
      items = Enum.map(fields, &"  - #{&1}")
      Enum.join(["mount_default_fields:" | items], "\n")
    end
    defp mount_default_fields(_), do: nil

    defp yaml_field(template, val) when is_binary(val) and val != "",
      do: String.replace(template, "~s", val)
    defp yaml_field(template, val) when is_integer(val),
      do: String.replace(template, "~s", to_string(val))
    defp yaml_field(_template, _), do: nil

    defp yaml_list_block(_header, _tpl, list) when list == [] or is_nil(list), do: nil
    defp yaml_list_block(header, tpl, list) do
      items = Enum.map(list, &String.replace(tpl, "~s", to_string(&1)))
      [header | items]
    end
  end
end
