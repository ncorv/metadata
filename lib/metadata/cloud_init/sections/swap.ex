defmodule Metadata.CloudInit.Sections.Swap do
  @moduledoc "Cloud-init swap section."

  defstruct [:swap]

  def from_config(%{swap: %{} = swap}), do: %__MODULE__{swap: swap}
  def from_config(_), do: %__MODULE__{swap: nil}

  defimpl Metadata.CloudInit.Section do
    def to_yaml(%{swap: nil}), do: nil
    def to_yaml(%{swap: s}) do
      lines =
        [
          "swap:",
          yaml_field("  filename: ~s", s.filename),
          yaml_field("  size: ~s", s.size),
          yaml_field("  maxsize: ~s", s.maxsize)
        ]
        |> Enum.reject(&is_nil/1)

      Enum.join(lines, "\n")
    end

    defp yaml_field(template, val) when is_binary(val) and val != "",
      do: String.replace(template, "~s", val)
    defp yaml_field(template, val) when is_integer(val),
      do: String.replace(template, "~s", to_string(val))
    defp yaml_field(_template, _), do: nil
  end
end
