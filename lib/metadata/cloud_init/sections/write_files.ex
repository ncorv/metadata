defmodule Metadata.CloudInit.Sections.WriteFiles do
  @moduledoc "Cloud-init write_files section."

  defstruct write_files: []

  def from_config(%{write_files: files}) when is_list(files) and files != [] do
    %__MODULE__{write_files: files}
  end

  def from_config(_), do: %__MODULE__{write_files: []}

  defimpl Metadata.CloudInit.Section do
    def to_yaml(%{write_files: []}), do: nil
    def to_yaml(%{write_files: files}) do
      {immediate, deferred} = Enum.split_with(files, &(!&1.defer))

      parts =
        [
          render_section("write_files:", immediate),
          render_section("write_files_deferred:", deferred)
        ]
        |> Enum.reject(&is_nil/1)

      if parts == [], do: nil, else: Enum.join(parts, "\n")
    end

    defp render_section(_header, []), do: nil
    defp render_section(header, files) do
      entries = Enum.map(files, &render_file/1)
      Enum.join([header | entries], "\n")
    end

    defp render_file(f) do
      [
        "  - path: #{f.path}",
        if(f.content, do: "    content: |\n#{indent(f.content, 6)}"),
        if(f.owner != "root:root", do: "    owner: #{f.owner}"),
        if(f.permissions != "0644", do: "    permissions: '#{f.permissions}'"),
        if(f.encoding != "text/plain", do: "    encoding: #{f.encoding}"),
        if(f.append == true, do: "    append: true")
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.join("\n")
    end

    defp indent(text, n) do
      pad = String.duplicate(" ", n)
      text |> String.split("\n") |> Enum.map_join("\n", &(pad <> &1))
    end
  end
end
