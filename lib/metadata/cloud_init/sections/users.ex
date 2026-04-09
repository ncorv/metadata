defmodule Metadata.CloudInit.Sections.Users do
  @moduledoc "Cloud-init users section."

  defstruct users: []

  def from_config(%{users: users}) when is_list(users) and users != [] do
    %__MODULE__{users: users}
  end

  def from_config(_), do: %__MODULE__{users: []}

  defimpl Metadata.CloudInit.Section do
    def to_yaml(%{users: []}) , do: nil
    def to_yaml(%{users: users}) do
      entries = Enum.map(users, &render_user/1)
      Enum.join(["users:" | entries], "\n")
    end

    defp render_user(u) do
      [
        "  - name: #{u.name}",
        yaml_field("    gecos: ~s", u.gecos),
        yaml_field("    homedir: ~s", u.homedir),
        yaml_field("    shell: ~s", u.shell),
        yaml_field("    uid: ~s", u.uid),
        yaml_field("    primary_group: ~s", u.primary_group),
        yaml_list_inline("    groups: ~s", u.groups),
        if(u.lock_passwd == false, do: "    lock_passwd: false"),
        yaml_field("    passwd: '~s'", u.passwd),
        yaml_field("    hashed_passwd: '~s'", u.hashed_passwd),
        yaml_field("    plain_text_passwd: '~s'", u.plain_text_passwd),
        if(u.no_create_home == true, do: "    no_create_home: true"),
        if(u.no_log_init == true, do: "    no_log_init: true"),
        if(u.no_user_group == true, do: "    no_user_group: true"),
        if(u.system == true, do: "    system: true"),
        yaml_field("    selinux_user: ~s", u.selinux_user),
        yaml_field("    sudo: '~s'", u.sudo),
        yaml_field("    snapuser: ~s", u.snapuser),
        yaml_field("    expiredate: '~s'", u.expiredate),
        yaml_field("    inactive: '~s'", u.inactive),
        if(u.ssh_redirect_user == true, do: "    ssh_redirect_user: true"),
        if(u.create_groups == false, do: "    create_groups: false"),
        yaml_list_block("    ssh_authorized_keys:", "      - ~s", u.ssh_authorized_keys),
        yaml_list_block("    ssh_import_id:", "      - ~s", u.ssh_import_id),
        yaml_list_block("    doas:", "      - '~s'", u.doas)
      ]
      |> List.flatten()
      |> Enum.reject(&is_nil/1)
      |> Enum.join("\n")
    end

    defp yaml_field(template, val) when is_binary(val) and val != "",
      do: String.replace(template, "~s", val)
    defp yaml_field(template, val) when is_integer(val),
      do: String.replace(template, "~s", to_string(val))
    defp yaml_field(_template, _), do: nil

    defp yaml_list_inline(_template, list) when list == [] or is_nil(list), do: nil
    defp yaml_list_inline(template, list),
      do: String.replace(template, "~s", Enum.join(list, ", "))

    defp yaml_list_block(_header, _tpl, list) when list == [] or is_nil(list), do: nil
    defp yaml_list_block(header, tpl, list) do
      items = Enum.map(list, &String.replace(tpl, "~s", to_string(&1)))
      [header | items]
    end
  end
end
