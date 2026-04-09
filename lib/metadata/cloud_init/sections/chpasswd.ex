defmodule Metadata.CloudInit.Sections.Chpasswd do
  @moduledoc "Cloud-init chpasswd section."

  defstruct [:chpasswd]

  def from_config(%{chpasswd: %{} = c}), do: %__MODULE__{chpasswd: c}
  def from_config(_), do: %__MODULE__{chpasswd: nil}

  defimpl Metadata.CloudInit.Section do
    def to_yaml(%{chpasswd: nil}), do: nil
    def to_yaml(%{chpasswd: c}) do
      user_lines =
        case c.users do
          users when is_list(users) and users != [] ->
            entries =
              Enum.flat_map(users, fn u ->
                [
                  "    - name: #{u["name"]}",
                  yaml_field("      password: '~s'", u["password"]),
                  yaml_field("      type: ~s", u["type"])
                ]
                |> Enum.reject(&is_nil/1)
              end)

            ["  users:" | entries]

          _ ->
            []
        end

      Enum.join(["chpasswd:", "  expire: #{c.expire}" | user_lines], "\n")
    end

    defp yaml_field(template, val) when is_binary(val) and val != "",
      do: String.replace(template, "~s", val)
    defp yaml_field(_template, _), do: nil
  end
end
