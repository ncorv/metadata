defmodule Metadata.CloudInit.Sections.Ssh do
  @moduledoc "Cloud-init ssh section."

  defstruct [:ssh]

  def from_config(%{ssh: %{} = ssh}), do: %__MODULE__{ssh: ssh}
  def from_config(_), do: %__MODULE__{ssh: nil}

  defimpl Metadata.CloudInit.Section do
    def to_yaml(%{ssh: nil}), do: nil
    def to_yaml(%{ssh: s}) do
      lines =
        [
          if(s.emit_keys_to_console == false, do: "  emit_keys_to_console: false"),
          yaml_list_block("  ssh_key_console_blacklist:", "    - ~s", s.ssh_key_console_blacklist),
          yaml_list_block("  ssh_fp_console_blacklist:", "    - ~s", s.ssh_fp_console_blacklist)
        ]
        |> List.flatten()
        |> Enum.reject(&is_nil/1)

      if lines == [], do: nil, else: Enum.join(["ssh:" | lines], "\n")
    end

    defp yaml_list_block(_header, _tpl, list) when list == [] or is_nil(list), do: nil
    defp yaml_list_block(header, tpl, list) do
      items = Enum.map(list, &String.replace(tpl, "~s", to_string(&1)))
      [header | items]
    end
  end
end
