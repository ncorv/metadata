defmodule Metadata.Hypervisor.VMParser do
  @moduledoc "Parses `virsh list --all` stdout into a list of VM maps."

  alias Metadata.Hypervisor.VMState

  @doc """
  Parses virsh output like:

      Id   Name            State
      ----------------------------
       1   ubuntu-vm       running
       -   stopped-vm      shut off

  Returns a list of maps:

      [%{id: "1", name: "ubuntu-vm", state: "running", display_state: "Running", css_class: "running"}, ...]
  """
  @spec parse(String.t()) :: [map()]
  def parse(output) when is_binary(output) do
    output
    |> String.split("\n")
    |> Enum.drop_while(&(not separator_line?(&1)))
    |> Enum.drop(1)
    |> Enum.reject(&blank_line?/1)
    |> Enum.map(&parse_line/1)
    |> Enum.reject(&is_nil/1)
  end

  def parse(_), do: []

  defp separator_line?(line), do: Regex.match?(~r/^\s*-+\s*$/, line)

  defp blank_line?(line), do: String.trim(line) == ""

  # virsh columns are fixed-width with spaces; split on 2+ spaces to handle
  # state values that contain a single space (e.g. "shut off").
  defp parse_line(line) do
    trimmed = String.trim(line)

    case Regex.run(~r/^(-|\d+)\s+(\S+)\s+(.+)$/, trimmed) do
      [_, id, name, state] ->
        raw_state = String.trim(state)
        norm = VMState.normalize(raw_state)

        %{
          id: id,
          name: name,
          state: raw_state,
          display_state: norm.display,
          css_class: norm.css_class
        }

      _ ->
        nil
    end
  end
end
