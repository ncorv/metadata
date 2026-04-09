defmodule Metadata.CloudInit.Sections.Growpart do
  @moduledoc "Cloud-init growpart section."

  defstruct [:growpart]

  def from_config(%{growpart: %{} = g}), do: %__MODULE__{growpart: g}
  def from_config(_), do: %__MODULE__{growpart: nil}

  defimpl Metadata.CloudInit.Section do
    def to_yaml(%{growpart: nil}), do: nil
    def to_yaml(%{growpart: g}) do
      lines =
        [
          "growpart:",
          "  mode: #{g.mode}",
          if(g.devices != ["/"],
            do: Enum.join(["  devices:" | Enum.map(g.devices, &"    - #{&1}")], "\n")
          ),
          if(g.ignore_growroot_disabled, do: "  ignore_growroot_disabled: true")
        ]
        |> Enum.reject(&is_nil/1)

      Enum.join(lines, "\n")
    end
  end
end
