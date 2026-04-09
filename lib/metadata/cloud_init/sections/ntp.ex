defmodule Metadata.CloudInit.Sections.Ntp do
  @moduledoc "Cloud-init ntp section."

  defstruct [:ntp]

  def from_config(%{ntp: %{} = ntp}), do: %__MODULE__{ntp: ntp}
  def from_config(_), do: %__MODULE__{ntp: nil}

  defimpl Metadata.CloudInit.Section do
    def to_yaml(%{ntp: nil}), do: nil
    def to_yaml(%{ntp: n}) do
      lines =
        [
          "ntp:",
          if(n.enabled == false, do: "  enabled: false"),
          yaml_field("  ntp_client: ~s", n.ntp_client),
          yaml_list_block("  pools:", "    - ~s", n.pools),
          yaml_list_block("  servers:", "    - ~s", n.servers),
          yaml_list_block("  peers:", "    - ~s", n.peers),
          yaml_list_block("  allow:", "    - ~s", n.allow)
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
