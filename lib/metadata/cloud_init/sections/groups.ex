defmodule Metadata.CloudInit.Sections.Groups do
  @moduledoc "Cloud-init groups section."

  defstruct groups: []

  def from_config(%{groups: groups}) when is_list(groups) and groups != [] do
    %__MODULE__{groups: groups}
  end

  def from_config(_), do: %__MODULE__{groups: []}

  defimpl Metadata.CloudInit.Section do
    def to_yaml(%{groups: []}), do: nil
    def to_yaml(%{groups: groups}) do
      entries =
        Enum.map(groups, fn g ->
          if g.members == [],
            do: "  - #{g.name}",
            else: "  - #{g.name}: [#{Enum.join(g.members, ", ")}]"
        end)

      Enum.join(["groups:" | entries], "\n")
    end
  end
end
