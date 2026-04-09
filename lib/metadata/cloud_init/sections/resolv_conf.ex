defmodule Metadata.CloudInit.Sections.ResolvConf do
  @moduledoc "Cloud-init resolv_conf section."

  defstruct [:resolv_conf]

  def from_config(%{resolv_conf: %{} = r}), do: %__MODULE__{resolv_conf: r}
  def from_config(_), do: %__MODULE__{resolv_conf: nil}

  defimpl Metadata.CloudInit.Section do
    def to_yaml(%{resolv_conf: nil}), do: nil
    def to_yaml(%{resolv_conf: r}) do
      lines =
        [
          "resolv_conf:",
          yaml_field("  domain: ~s", r.domain),
          yaml_list_block("  nameservers:", "    - ~s", r.nameservers),
          yaml_list_block("  searchdomains:", "    - ~s", r.searchdomains),
          (if is_map(r.options) and map_size(r.options) > 0 do
            opt_lines = Enum.map(r.options, fn {k, v} -> "    #{k}: #{v}" end)
            ["  options:" | opt_lines]
          else
            []
          end)
        ]
        |> List.flatten()
        |> Enum.reject(&is_nil/1)

      Enum.join(lines, "\n")
    end

    defp yaml_field(template, val) when is_binary(val) and val != "",
      do: String.replace(template, "~s", val)
    defp yaml_field(_template, _), do: nil

    defp yaml_list_block(_header, _tpl, list) when list == [] or is_nil(list), do: nil
    defp yaml_list_block(header, tpl, list) do
      items = Enum.map(list, &String.replace(tpl, "~s", to_string(&1)))
      [header | items]
    end
  end
end
