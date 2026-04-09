defmodule Metadata.YamlConfigParser do
  @moduledoc """
  Parses a cloud-init YAML string into params suitable for Config.changeset/2.

  Key differences between cloud-init YAML keys and our Config schema:
    - disk_setup (YAML map)  → disk_setups (Config has_many)
    - fs_setup (YAML list)   → fs_setups (Config has_many)
    - mounts (YAML list)     → mount_entries (Config has_many)
  """

  @doc """
  Parses a cloud-init YAML string and returns {:ok, params} or {:error, reason}.
  `mac` is passed separately (it is our DB key, not a cloud-init field).
  """
  @spec parse(binary(), binary()) :: {:ok, map()} | {:error, String.t()}
  def parse(yaml_string, mac) when is_binary(yaml_string) do
    cleaned = strip_ghost_markers(yaml_string)

    case YamlElixir.read_from_string(cleaned) do
      {:ok, nil} ->
        {:ok, %{"mac" => mac}}

      {:ok, data} when is_map(data) ->
        params = to_config_params(data, mac)
        {:ok, params}

      {:ok, _other} ->
        {:error, "YAML must be a mapping (key: value pairs at the top level)"}

      {:error, reason} ->
        {:error, format_yaml_error(reason)}
    end
  end

  # Remove [...] ghost placeholders so yaml_elixir can parse cleanly.
  # - "key: [...]"  -> "key:" (null value - will be skipped downstream)
  # - "  - [...]"   -> remove the line entirely
  # - "  - [a, b]"  -> remove template mount entries
  #
  # Use [^\S\n] (horizontal whitespace only) instead of \s for the
  # trailing whitespace match. \s includes \n, so \s*\n? would greedily eat
  # the leading indent of the NEXT line and break YAML structure.
  defp strip_ghost_markers(yaml) do
    yaml
    |> String.replace(~r/:[^\S\n]*\[\.\.\.\]/, ":")
    |> String.replace(~r/^[^\S\n]*-[^\S\n]*\[\.\.\.\][^\S\n]*\n?/m, "")
    |> String.replace(~r/^[^\S\n]*-[^\S\n]*\[[^\]]+,[^\]]+\][^\S\n]*\n?/m, "")
  end

  defp format_yaml_error(%{message: msg}), do: msg
  defp format_yaml_error(reason) when is_binary(reason), do: reason
  defp format_yaml_error(reason), do: inspect(reason)

  defp to_config_params(data, mac) do
    %{"mac" => mac}
    |> put_scalar(data, "hostname")
    |> put_scalar(data, "fqdn")
    |> put_scalar(data, "timezone")
    |> put_scalar(data, "locale")
    |> put_boolean(data, "manage_etc_hosts")
    |> put_boolean(data, "manage_resolv_conf")
    |> put_scalar(data, "final_message")
    |> put_boolean(data, "ssh_pwauth")
    |> put_scalar(data, "password")
    |> put_boolean(data, "package_update")
    |> put_boolean(data, "package_upgrade")
    |> put_boolean(data, "package_reboot_if_required")
    |> put_list(data, "packages")
    |> put_list(data, "runcmd")
    |> put_list(data, "bootcmd")
    |> put_device_aliases(data)
    |> put_mount_default_fields(data)
    |> put_users(data)
    |> put_groups(data)
    |> put_chpasswd(data)
    |> put_write_files(data)
    |> put_disk_setups(data)
    |> put_fs_setups(data)
    |> put_mount_entries(data)
    |> put_ssh(data)
    |> put_ntp(data)
    |> put_apt(data)
    |> put_resolv_conf(data)
    |> put_swap(data)
    |> put_growpart(data)
    |> put_phone_home(data)
    |> put_power_state(data)
  end

  defp put_scalar(params, data, key) do
    case Map.get(data, key) do
      nil -> params
      val -> Map.put(params, key, coerce_string(val))
    end
  end

  defp put_boolean(params, data, key) do
    case Map.get(data, key) do
      nil -> params
      val -> Map.put(params, key, coerce_string(val))
    end
  end

  defp put_list(params, data, key) do
    case Map.get(data, key) do
      nil -> params
      [] -> params
      list when is_list(list) -> Map.put(params, key, Enum.map(list, &to_string/1))
      val -> Map.put(params, key, [to_string(val)])
    end
  end

  defp put_device_aliases(params, %{"device_aliases" => aliases}) when is_map(aliases) do
    Map.put(params, "device_aliases", aliases)
  end

  defp put_device_aliases(params, _), do: params

  defp put_mount_default_fields(params, %{"mount_default_fields" => fields}) when is_list(fields) do
    Map.put(params, "mount_default_fields", Enum.map(fields, &to_string/1))
  end

  defp put_mount_default_fields(params, _), do: params

  defp coerce_string(true), do: "true"
  defp coerce_string(false), do: "false"
  defp coerce_string(nil), do: nil
  defp coerce_string(v) when is_integer(v), do: to_string(v)
  defp coerce_string(v) when is_float(v), do: to_string(v)
  defp coerce_string(v) when is_binary(v), do: v
  defp coerce_string(v), do: inspect(v)

  defp put_users(params, %{"users" => users}) when is_list(users) and users != [] do
    user_map = build_assoc_map(users, &parse_user/1)
    if map_size(user_map) == 0, do: params, else: Map.put(params, "users", user_map)
  end

  defp put_users(params, _), do: params

  defp parse_user(u) when is_map(u) do
    %{}
    |> scalar_field(u, "name")
    |> scalar_field(u, "gecos")
    |> scalar_field(u, "homedir")
    |> scalar_field(u, "shell")
    |> scalar_field(u, "uid")
    |> scalar_field(u, "primary_group")
    |> scalar_field(u, "passwd")
    |> scalar_field(u, "hashed_passwd")
    |> scalar_field(u, "plain_text_passwd")
    |> scalar_field(u, "sudo")
    |> scalar_field(u, "snapuser")
    |> scalar_field(u, "expiredate")
    |> scalar_field(u, "inactive")
    |> scalar_field(u, "selinux_user")
    |> bool_field(u, "lock_passwd")
    |> bool_field(u, "no_create_home")
    |> bool_field(u, "no_log_init")
    |> bool_field(u, "no_user_group")
    |> bool_field(u, "system")
    |> bool_field(u, "ssh_redirect_user")
    |> bool_field(u, "create_groups")
    |> list_field(u, "groups")
    |> list_field(u, "ssh_authorized_keys")
    |> list_field(u, "ssh_import_id")
    |> list_field(u, "doas")
  end

  defp parse_user(_), do: %{}

  defp put_groups(params, %{"groups" => groups}) when is_list(groups) and groups != [] do
    group_map = build_assoc_map(groups, &parse_group/1)
    if map_size(group_map) == 0, do: params, else: Map.put(params, "groups", group_map)
  end

  defp put_groups(params, _), do: params

  defp parse_group(g) when is_map(g) do
    %{}
    |> scalar_field(g, "name")
    |> list_field(g, "members")
  end

  defp parse_group(g) when is_binary(g), do: %{"name" => g, "members" => []}
  defp parse_group(_), do: %{}

  defp put_write_files(params, %{"write_files" => files}) when is_list(files) and files != [] do
    file_map = build_assoc_map(files, &parse_write_file/1)
    if map_size(file_map) == 0, do: params, else: Map.put(params, "write_files", file_map)
  end

  defp put_write_files(params, _), do: params

  defp parse_write_file(f) when is_map(f) do
    %{}
    |> scalar_field(f, "path")
    |> scalar_field(f, "content")
    |> scalar_field(f, "owner")
    |> scalar_field(f, "permissions")
    |> scalar_field(f, "encoding")
    |> bool_field(f, "append")
    |> bool_field(f, "defer")
  end

  defp parse_write_file(_), do: %{}

  # Disk_setups (YAML: disk_setup is a map of device -> settings)
  defp put_disk_setups(params, %{"disk_setup" => disk_setup})
       when is_map(disk_setup) and map_size(disk_setup) > 0 do
    disk_map =
      disk_setup
      |> Enum.with_index()
      |> Map.new(fn {{device, config}, i} ->
        entry =
          %{"device" => device}
          |> scalar_field(config || %{}, "table_type")
          |> bool_field(config || %{}, "overwrite")

        {to_string(i), entry}
      end)

    Map.put(params, "disk_setups", disk_map)
  end

  defp put_disk_setups(params, _), do: params

  defp put_fs_setups(params, %{"fs_setup" => setups}) when is_list(setups) and setups != [] do
    fs_map = build_assoc_map(setups, &parse_fs_setup/1)
    if map_size(fs_map) == 0, do: params, else: Map.put(params, "fs_setups", fs_map)
  end

  defp put_fs_setups(params, _), do: params

  defp parse_fs_setup(f) when is_map(f) do
    %{}
    |> scalar_field(f, "label")
    |> scalar_field(f, "filesystem")
    |> scalar_field(f, "device")
    |> scalar_field(f, "partition")
    |> scalar_field(f, "cmd")
    |> bool_field(f, "overwrite")
  end

  defp parse_fs_setup(_), do: %{}

  # Mount_entries (YAML: mounts is a list of arrays)
  defp put_mount_entries(params, %{"mounts" => mounts}) when is_list(mounts) and mounts != [] do
    mount_map = build_assoc_map(mounts, &parse_mount/1)
    if map_size(mount_map) == 0, do: params, else: Map.put(params, "mount_entries", mount_map)
  end

  defp put_mount_entries(params, _), do: params

  defp parse_mount(list) when is_list(list) do
    [device, mountpoint, filesystem, options, dump, passno | _] =
      list ++ [nil, nil, nil, nil, nil, nil]

    %{}
    |> put_if_present("device", device)
    |> put_if_present("mountpoint", mountpoint)
    |> put_if_present("filesystem", filesystem)
    |> put_if_present("options", options)
    |> put_if_present("dump", dump)
    |> put_if_present("passno", passno)
  end

  defp parse_mount(_), do: %{}

  defp put_chpasswd(params, %{"chpasswd" => cp}) when is_map(cp) do
    expire =
      case Map.get(cp, "expire") do
        nil -> nil
        v -> coerce_string(v)
      end

    users =
      case Map.get(cp, "users") do
        list when is_list(list) and list != [] ->
          list
          |> Enum.map(fn u ->
            %{}
            |> put_if_present("name", Map.get(u, "name"))
            |> put_if_present("password", Map.get(u, "password"))
            |> put_if_present("type", Map.get(u, "type"))
          end)
          |> Enum.reject(&(&1 == %{}))

        _ ->
          []
      end

    entry =
      %{}
      |> then(fn e -> if expire != nil, do: Map.put(e, "expire", expire), else: e end)
      |> then(fn e -> if users != [], do: Map.put(e, "users", users), else: e end)

    if entry == %{}, do: params, else: Map.put(params, "chpasswd", entry)
  end

  defp put_chpasswd(params, _), do: params

  defp put_ssh(params, %{"ssh" => ssh}) when is_map(ssh) do
    entry =
      %{}
      |> bool_field(ssh, "emit_keys_to_console")
      |> list_field(ssh, "ssh_key_console_blacklist")
      |> list_field(ssh, "ssh_fp_console_blacklist")

    if entry == %{}, do: params, else: Map.put(params, "ssh", entry)
  end

  defp put_ssh(params, _), do: params

  defp put_ntp(params, %{"ntp" => ntp}) when is_map(ntp) do
    entry =
      %{}
      |> bool_field(ntp, "enabled")
      |> scalar_field(ntp, "ntp_client")
      |> list_field(ntp, "servers")
      |> list_field(ntp, "pools")
      |> list_field(ntp, "peers")
      |> list_field(ntp, "allow")

    if entry == %{}, do: params, else: Map.put(params, "ntp", entry)
  end

  defp put_ntp(params, _), do: params

  defp put_apt(params, %{"apt" => apt}) when is_map(apt) do
    entry =
      %{}
      |> bool_field(apt, "preserve_sources_list")
      |> scalar_field(apt, "http_proxy")
      |> scalar_field(apt, "https_proxy")
      |> scalar_field(apt, "ftp_proxy")
      |> scalar_field(apt, "sources_list")
      |> scalar_field(apt, "conf")
      |> scalar_field(apt, "add_apt_repo_match")
      |> list_field(apt, "disable_suites")
      |> then(fn e ->
        case Map.get(apt, "primary") do
          v when is_map(v) and map_size(v) > 0 -> Map.put(e, "primary", v)
          v when is_list(v) and v != [] -> Map.put(e, "primary", v)
          _ -> e
        end
      end)
      |> then(fn e ->
        case Map.get(apt, "security") do
          v when is_map(v) and map_size(v) > 0 -> Map.put(e, "security", v)
          v when is_list(v) and v != [] -> Map.put(e, "security", v)
          _ -> e
        end
      end)
      |> then(fn e ->
        case Map.get(apt, "debconf_selections") do
          v when is_map(v) and map_size(v) > 0 -> Map.put(e, "debconf_selections", v)
          _ -> e
        end
      end)
      |> then(fn e ->
        case Map.get(apt, "sources") do
          v when is_map(v) and map_size(v) > 0 -> Map.put(e, "sources", v)
          v when is_list(v) and v != [] -> Map.put(e, "sources", v)
          _ -> e
        end
      end)

    if entry == %{}, do: params, else: Map.put(params, "apt", entry)
  end

  defp put_apt(params, _), do: params

  defp put_resolv_conf(params, %{"resolv_conf" => rc}) when is_map(rc) do
    entry =
      %{}
      |> scalar_field(rc, "domain")
      |> list_field(rc, "nameservers")
      |> list_field(rc, "searchdomains")
      |> then(fn e ->
        case Map.get(rc, "options") do
          opts when is_map(opts) and map_size(opts) > 0 -> Map.put(e, "options", opts)
          _ -> e
        end
      end)

    if entry == %{}, do: params, else: Map.put(params, "resolv_conf", entry)
  end

  defp put_resolv_conf(params, _), do: params

  defp put_swap(params, %{"swap" => swap}) when is_map(swap) do
    entry =
      %{}
      |> scalar_field(swap, "filename")
      |> scalar_field(swap, "size")
      |> scalar_field(swap, "maxsize")

    if entry == %{}, do: params, else: Map.put(params, "swap", entry)
  end

  defp put_swap(params, _), do: params

  defp put_growpart(params, %{"growpart" => gp}) when is_map(gp) do
    entry =
      %{}
      |> scalar_field(gp, "mode")
      |> list_field(gp, "devices")
      |> bool_field(gp, "ignore_growroot_disabled")

    if entry == %{}, do: params, else: Map.put(params, "growpart", entry)
  end

  defp put_growpart(params, _), do: params

  defp put_phone_home(params, %{"phone_home" => ph}) when is_map(ph) do
    entry =
      %{}
      |> scalar_field(ph, "url")
      |> scalar_field(ph, "post")
      |> scalar_field(ph, "tries")

    if entry == %{}, do: params, else: Map.put(params, "phone_home", entry)
  end

  defp put_phone_home(params, _), do: params

  defp put_power_state(params, %{"power_state" => ps}) when is_map(ps) do
    entry =
      %{}
      |> scalar_field(ps, "mode")
      |> scalar_field(ps, "delay")
      |> scalar_field(ps, "message")
      |> scalar_field(ps, "timeout")
      |> scalar_field(ps, "condition")

    if entry == %{}, do: params, else: Map.put(params, "power_state", entry)
  end

  defp put_power_state(params, _), do: params

  defp scalar_field(params, data, key) when is_map(data) do
    case Map.get(data, key) do
      nil -> params
      "" -> params
      val -> Map.put(params, key, coerce_string(val))
    end
  end

  defp scalar_field(params, _, _), do: params

  defp bool_field(params, data, key) when is_map(data) do
    case Map.get(data, key) do
      nil -> params
      val -> Map.put(params, key, coerce_string(val))
    end
  end

  defp bool_field(params, _, _), do: params

  defp list_field(params, data, key) when is_map(data) do
    case Map.get(data, key) do
      nil -> params
      [] -> params
      list when is_list(list) -> Map.put(params, key, Enum.map(list, &to_string/1))
      val -> Map.put(params, key, [to_string(val)])
    end
  end

  defp list_field(params, _, _), do: params

  defp put_if_present(params, _key, nil), do: params
  defp put_if_present(params, key, val), do: Map.put(params, key, to_string(val))

  # Builds an index-keyed map from a list, skipping any entries that parsed to %{}.
  defp build_assoc_map(list, parse_fn) do
    list
    |> Enum.map(parse_fn)
    |> Enum.reject(&(&1 == %{}))
    |> Enum.with_index()
    |> Map.new(fn {entry, i} -> {to_string(i), entry} end)
  end
end
