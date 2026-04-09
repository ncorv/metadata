defmodule Metadata.CloudInit.Sections.Execution do
  @moduledoc "Cloud-init execution section: runcmd, bootcmd, phone_home, power_state."

  defstruct runcmd: [], bootcmd: [], phone_home: nil, power_state: nil, mac: nil, metadata_url: nil

  def from_config(config, mac, metadata_url) do
    %__MODULE__{
      runcmd: config.runcmd || [],
      bootcmd: config.bootcmd || [],
      phone_home: config.phone_home,
      power_state: config.power_state,
      mac: mac,
      metadata_url: metadata_url
    }
  end

  defimpl Metadata.CloudInit.Section do
    def to_yaml(s) do
      parts =
        [
          phone_home(s.phone_home),
          power_state(s.power_state),
          runcmd(s.runcmd, s.mac, s.metadata_url),
          bootcmd(s.bootcmd)
        ]
        |> Enum.reject(&is_nil/1)

      if parts == [], do: nil, else: Enum.join(parts, "\n")
    end

    defp phone_home(%{} = ph) do
      Enum.join(
        [
          "phone_home:",
          "  url: #{ph.url}",
          "  post: #{ph.post}",
          "  tries: #{ph.tries}"
        ],
        "\n"
      )
    end
    defp phone_home(_), do: nil

    defp power_state(%{} = p) do
      lines =
        [
          "power_state:",
          "  mode: #{p.mode}",
          yaml_field("  delay: ~s", p.delay),
          yaml_field("  message: '~s'", p.message),
          if(p.timeout, do: "  timeout: #{p.timeout}"),
          yaml_field("  condition: ~s", p.condition)
        ]
        |> Enum.reject(&is_nil/1)

      Enum.join(lines, "\n")
    end
    defp power_state(_), do: nil

    defp runcmd(cmds, mac, metadata_url) when is_list(cmds) and cmds != [] do
      deployed_cmd = "curl -s -X POST '#{metadata_url}/boot/deployed?mac=#{mac}'"
      all_cmds = cmds ++ [deployed_cmd]
      Enum.join(["runcmd:" | Enum.map(all_cmds, &"  - #{&1}")], "\n")
    end
    defp runcmd(_, mac, metadata_url) do
      deployed_cmd = "curl -s -X POST '#{metadata_url}/boot/deployed?mac=#{mac}'"
      Enum.join(["runcmd:", "  - #{deployed_cmd}"], "\n")
    end

    defp bootcmd(cmds) when is_list(cmds) and cmds != [] do
      Enum.join(["bootcmd:" | Enum.map(cmds, &"  - #{&1}")], "\n")
    end
    defp bootcmd(_), do: nil

    defp yaml_field(template, val) when is_binary(val) and val != "",
      do: String.replace(template, "~s", val)
    defp yaml_field(template, val) when is_integer(val),
      do: String.replace(template, "~s", to_string(val))
    defp yaml_field(_template, _), do: nil
  end
end
