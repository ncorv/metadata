defmodule Metadata.CloudInit.Sections.Apt do
  @moduledoc "Cloud-init apt section."

  defstruct [:apt]

  def from_config(%{apt: %{} = apt}), do: %__MODULE__{apt: apt}
  def from_config(_), do: %__MODULE__{apt: nil}

  defimpl Metadata.CloudInit.Section do
    def to_yaml(%{apt: nil}), do: nil
    def to_yaml(%{apt: a}) do
      lines =
        [
          "apt:",
          if(a.preserve_sources_list == true, do: "  preserve_sources_list: true"),
          yaml_list_block("  disable_suites:", "    - ~s", a.disable_suites),
          if(is_binary(a.conf) and a.conf != "", do: "  conf: |\n#{indent(a.conf, 4)}"),
          yaml_field("  http_proxy: ~s", a.http_proxy),
          yaml_field("  https_proxy: ~s", a.https_proxy),
          yaml_field("  ftp_proxy: ~s", a.ftp_proxy),
          yaml_field("  add_apt_repo_match: ~s", a.add_apt_repo_match),
          if(is_binary(a.sources_list) and a.sources_list != "",
            do: "  sources_list: |\n#{indent(a.sources_list, 4)}"
          ),
          if((is_map(a.primary) and map_size(a.primary) > 0) or
               (is_list(a.primary) and a.primary != []),
             do: "  primary: #{Jason.encode!(a.primary)}"
          ),
          if((is_map(a.security) and map_size(a.security) > 0) or
               (is_list(a.security) and a.security != []),
             do: "  security: #{Jason.encode!(a.security)}"
          ),
          if(is_map(a.debconf_selections) and map_size(a.debconf_selections) > 0,
             do: "  debconf_selections: #{Jason.encode!(a.debconf_selections)}"
          ),
          if((is_map(a.sources) and map_size(a.sources) > 0) or
               (is_list(a.sources) and a.sources != []),
             do: "  sources: #{Jason.encode!(a.sources)}"
          )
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

    defp indent(text, n) do
      pad = String.duplicate(" ", n)
      text |> String.split("\n") |> Enum.map_join("\n", &(pad <> &1))
    end
  end
end
