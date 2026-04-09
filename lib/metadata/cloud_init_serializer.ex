defmodule Metadata.CloudInitSerializer do
  @moduledoc """
  Serializes a Config struct to an editable cloud-init YAML string.

  Unlike `Metadata.CloudInit.render/3`, this does NOT substitute MAC address
  or metadata_url placeholders ... it renders what is stored in the DB so the
  user can edit the raw values.
  """

  alias Metadata.Models.Config

  @doc """
  Returns a YAML string with EVERY key from our DB schema present.

  Set values appear as actual YAML values.
  Unset values appear as `[...]` ... a placeholder the user clicks to fill in.

  Used as the initial editor content for both new and existing configs.
  """
  @spec to_full_template(Config.t()) :: String.t()
  def to_full_template(%Config{} = config) do
    loaded = seed_for_template(config)

    sections = [
      "#cloud-config",
      "",
      tpl_scalar(loaded.hostname, "hostname"),
      tpl_scalar(loaded.fqdn, "fqdn"),
      tpl_scalar(loaded.locale, "locale"),
      tpl_scalar(loaded.timezone, "timezone"),
      "",
      tpl_flag(loaded.manage_etc_hosts, "manage_etc_hosts"),
      tpl_flag(loaded.manage_resolv_conf, "manage_resolv_conf"),
      tpl_flag(loaded.ssh_pwauth, "ssh_pwauth"),
      "",
      tpl_scalar(loaded.final_message, "final_message"),
      tpl_scalar(loaded.password, "password"),
      "",
      tpl_list(loaded.packages, "packages"),
      tpl_flag(loaded.package_update, "package_update"),
      tpl_flag(loaded.package_upgrade, "package_upgrade"),
      tpl_flag(loaded.package_reboot_if_required, "package_reboot_if_required"),
      "",
      tpl_list(loaded.runcmd, "runcmd"),
      "",
      tpl_list(loaded.bootcmd, "bootcmd"),
      "",
      tpl_users(loaded.users),
      "",
      tpl_groups(loaded.groups),
      "",
      tpl_chpasswd(loaded.chpasswd),
      "",
      tpl_write_files(loaded.write_files),
      "",
      tpl_ssh(loaded.ssh),
      "",
      tpl_ntp(loaded.ntp),
      "",
      tpl_apt(loaded.apt),
      "",
      tpl_resolv_conf(loaded.resolv_conf),
      "",
      tpl_disk_setup(loaded.disk_setups),
      "",
      tpl_fs_setup(loaded.fs_setups),
      "",
      tpl_mounts(loaded.mount_entries),
      "",
      tpl_swap(loaded.swap),
      "",
      tpl_growpart(loaded.growpart),
      "",
      tpl_phone_home(loaded.phone_home),
      "",
      tpl_power_state(loaded.power_state)
    ]

    sections
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n")
    |> then(&(&1 <> "\n"))
  end

  # Seed unloaded associations with appropriate defaults for template rendering
  defp seed_for_template(config) do
    config
    |> seed_assoc(:users, [])
    |> seed_assoc(:groups, [])
    |> seed_assoc(:write_files, [])
    |> seed_assoc(:disk_setups, [])
    |> seed_assoc(:fs_setups, [])
    |> seed_assoc(:mount_entries, [])
    |> seed_assoc(:chpasswd, nil)
    |> seed_assoc(:ssh, nil)
    |> seed_assoc(:ntp, nil)
    |> seed_assoc(:apt, nil)
    |> seed_assoc(:resolv_conf, nil)
    |> seed_assoc(:swap, nil)
    |> seed_assoc(:growpart, nil)
    |> seed_assoc(:phone_home, nil)
    |> seed_assoc(:power_state, nil)
  end

  @spec seed_assoc(Config.t(), atom(), any()) :: Config.t()
  defp seed_assoc(config, key, default) do
    case Map.get(config, key) do
      %Ecto.Association.NotLoaded{} -> Map.put(config, key, default)
      nil -> Map.put(config, key, default)
      _ -> config
    end
  end

  # Scalar: show value or placeholder
  defp tpl_scalar(val, key) when is_binary(val) and val != "", do: "#{key}: #{val}"
  defp tpl_scalar(_, key), do: "#{key}: [...]"

  # Boolean/flag: show true/false or placeholder
  defp tpl_flag(true, key), do: "#{key}: true"
  defp tpl_flag(false, key), do: "#{key}: false"
  defp tpl_flag(_, key), do: "#{key}: [...]"

  # List: show items or single placeholder item
  defp tpl_list(list, key) when is_list(list) and list != [] do
    lines = Enum.map(list, &"  - #{&1}")
    Enum.join(["#{key}:" | lines], "\n")
  end
  defp tpl_list(_, key), do: "#{key}:\n  - [...]"

  # Users: render existing entries or show template user
  defp tpl_users([]) do
    """
    users:
      - name: [...]
        gecos: [...]
        homedir: [...]
        shell: [...]
        uid: [...]
        primary_group: [...]
        groups: [...]
        lock_passwd: [...]
        passwd: [...]
        hashed_passwd: [...]
        plain_text_passwd: [...]
        no_create_home: [...]
        no_log_init: [...]
        no_user_group: [...]
        system: [...]
        ssh_authorized_keys:
          - [...]
        ssh_import_id:
          - [...]
        ssh_redirect_user: [...]
        create_groups: [...]
        sudo: [...]
        doas:
          - [...]
        snapuser: [...]
        selinux_user: [...]
        expiredate: [...]
        inactive: [...]
    """
    |> String.trim_trailing()
  end

  defp tpl_users(users) when is_list(users) do
    entries = Enum.map(users, &tpl_user/1)
    Enum.join(["users:" | entries], "\n")
  end

  # Full-template user: shows EVERY schema field, with [...] for unset values.
  defp tpl_user(u) do
    scalar_lines = [
      "  - name: #{tpl_v(u.name)}",
      "    gecos: #{tpl_v(u.gecos)}",
      "    homedir: #{tpl_v(u.homedir)}",
      "    shell: #{tpl_v(u.shell)}",
      "    uid: #{if is_integer(u.uid), do: u.uid, else: "[...]"}",
      "    primary_group: #{tpl_v(u.primary_group)}",
      "    groups: #{tpl_inline(u.groups)}",
      "    lock_passwd: #{tpl_b(u.lock_passwd)}",
      "    passwd: #{tpl_q(u.passwd)}",
      "    hashed_passwd: #{tpl_v(u.hashed_passwd)}",
      "    plain_text_passwd: #{tpl_v(u.plain_text_passwd)}",
      "    no_create_home: #{tpl_b(u.no_create_home)}",
      "    no_log_init: #{tpl_b(u.no_log_init)}",
      "    no_user_group: #{tpl_b(u.no_user_group)}",
      "    system: #{tpl_b(u.system)}"
    ]

    (scalar_lines
    ++ tpl_bl(u.ssh_authorized_keys, "    ssh_authorized_keys", "      ")
    ++ tpl_bl(u.ssh_import_id,       "    ssh_import_id",       "      ")
    ++ [
      "    ssh_redirect_user: #{tpl_b(u.ssh_redirect_user)}",
      "    create_groups: #{tpl_b(u.create_groups)}",
      "    sudo: #{tpl_q(u.sudo)}"
    ]
    ++ tpl_bl(u.doas, "    doas", "      ")
    ++ [
      "    snapuser: #{tpl_v(u.snapuser)}",
      "    selinux_user: #{tpl_v(u.selinux_user)}",
      "    expiredate: #{tpl_v(u.expiredate)}",
      "    inactive: #{tpl_v(u.inactive)}"
    ])
    |> Enum.join("\n")
  end

  # tpl micro-helpers (used only inside tpl_user)
  defp tpl_v(v) when is_binary(v) and v != "", do: v
  defp tpl_v(_), do: "[...]"

  defp tpl_b(true), do: "true"
  defp tpl_b(false), do: "false"
  defp tpl_b(_), do: "[...]"

  defp tpl_q(v) when is_binary(v) and v != "", do: "'#{v}'"
  defp tpl_q(_), do: "[...]"

  defp tpl_inline(list) when is_list(list) and list != [], do: "[#{Enum.join(list, ", ")}]"
  defp tpl_inline(_), do: "[...]"

  defp tpl_bl(list, key, ind) when is_list(list) and list != [] do
    ["#{key}:"] ++ Enum.map(list, &"#{ind}- #{&1}")
  end
  defp tpl_bl(_, key, ind), do: ["#{key}:", "#{ind}- [...]"]

  # Groups: render existing or show template
  defp tpl_groups([]) do
    "groups:\n  - name: [...]\n    members: [...]"
  end

  defp tpl_groups(groups) when is_list(groups) do
    entries = Enum.map(groups, fn g ->
      members = if g.members not in [nil, []], do: "[#{Enum.join(g.members, ", ")}]", else: "[...]"
      "  - name: #{if present?(g.name), do: g.name, else: "[...]"}\n    members: #{members}"
    end)
    Enum.join(["groups:" | entries], "\n")
  end

  # Chpasswd: show existing or template
  defp tpl_chpasswd(nil) do
    "chpasswd:\n  expire: [...]\n  users:\n    - name: [...]\n      password: [...]\n      type: [...]"
  end

  defp tpl_chpasswd(%{expire: exp, users: users}) do
    expire_line = if(exp != nil, do: "  expire: #{exp}", else: "  expire: [...]")

    user_lines =
      case users do
        list when is_list(list) and list != [] ->
          Enum.flat_map(list, fn u ->
            [
              "    - name: #{Map.get(u, "name", "[...]")}",
              "      password: #{Map.get(u, "password", "[...]")}",
              if(Map.get(u, "type"), do: "      type: #{Map.get(u, "type")}", else: "      type: [...]")
            ]
            |> Enum.reject(&is_nil/1)
          end)

        _ ->
          ["    - name: [...]", "      password: [...]", "      type: [...]"]
      end

    Enum.join(["chpasswd:", expire_line, "  users:" | user_lines], "\n")
  end

  # Write files: show existing or template
  defp tpl_write_files([]) do
    "write_files:\n  - path: [...]\n    content: [...]\n    owner: [...]\n    permissions: [...]\n    encoding: [...]\n    append: [...]\n    defer: [...]"
  end

  defp tpl_write_files(files) when is_list(files) do
    entries = Enum.map(files, fn f ->
      [
        "  - path: #{if present?(f.path), do: f.path, else: "[...]"}",
        "    content: #{if present?(f.content), do: "|\n#{indent(f.content, 6)}", else: "[...]"}",
        "    owner: #{if present?(f.owner), do: f.owner, else: "[...]"}",
        "    permissions: #{if present?(f.permissions), do: "'#{f.permissions}'", else: "[...]"}",
        "    encoding: #{if present?(f.encoding), do: f.encoding, else: "[...]"}",
        "    append: #{if f.append != nil, do: f.append, else: "[...]"}",
        "    defer: #{if f.defer != nil, do: f.defer, else: "[...]"}"
      ]
      |> Enum.join("\n")
    end)
    Enum.join(["write_files:" | entries], "\n")
  end

  # SSH: show section with values or placeholders
  defp tpl_ssh(nil) do
    "ssh:\n  emit_keys_to_console: [...]\n  ssh_key_console_blacklist:\n    - [...]\n  ssh_fp_console_blacklist:\n    - [...]"
  end

  defp tpl_ssh(%{} = s) do
    emit = case s.emit_keys_to_console do
      nil -> "  emit_keys_to_console: [...]"
      v   -> "  emit_keys_to_console: #{v}"
    end

    blacklist1 =
      case s.ssh_key_console_blacklist do
        list when is_list(list) and list != [] ->
          ["  ssh_key_console_blacklist:" | Enum.map(list, &"    - #{&1}")]
        _ ->
          ["  ssh_key_console_blacklist:", "    - [...]"]
      end

    blacklist2 =
      case s.ssh_fp_console_blacklist do
        list when is_list(list) and list != [] ->
          ["  ssh_fp_console_blacklist:" | Enum.map(list, &"    - #{&1}")]
        _ ->
          ["  ssh_fp_console_blacklist:", "    - [...]"]
      end

    (["ssh:", emit] ++ blacklist1 ++ blacklist2)
    |> Enum.join("\n")
  end

  # NTP: show section with values or placeholders
  defp tpl_ntp(nil) do
    "ntp:\n  enabled: [...]\n  ntp_client: [...]\n  servers:\n    - [...]\n  pools:\n    - [...]\n  peers:\n    - [...]\n  allow:\n    - [...]"
  end

  defp tpl_ntp(%{} = n) do
    [
      "ntp:",
      "  enabled: #{if n.enabled != nil, do: n.enabled, else: "[...]"}",
      "  ntp_client: #{if present?(n.ntp_client), do: n.ntp_client, else: "[...]"}"
    ]
    |> Enum.concat(tpl_sublist(n.servers, "  servers:"))
    |> Enum.concat(tpl_sublist(n.pools, "  pools:"))
    |> Enum.concat(tpl_sublist(n.peers, "  peers:"))
    |> Enum.concat(tpl_sublist(n.allow, "  allow:"))
    |> Enum.join("\n")
  end

  # APT
  defp tpl_apt(nil) do
    "apt:\n  preserve_sources_list: [...]\n  http_proxy: [...]\n  https_proxy: [...]\n  ftp_proxy: [...]\n  sources_list: [...]\n  conf: [...]\n  add_apt_repo_match: [...]\n  disable_suites:\n    - [...]"
  end

  defp tpl_apt(%{} = a) do
    [
      "apt:",
      "  preserve_sources_list: #{if a.preserve_sources_list != nil, do: a.preserve_sources_list, else: "[...]"}",
      "  http_proxy: #{if present?(a.http_proxy), do: a.http_proxy, else: "[...]"}",
      "  https_proxy: #{if present?(a.https_proxy), do: a.https_proxy, else: "[...]"}",
      "  ftp_proxy: #{if present?(a.ftp_proxy), do: a.ftp_proxy, else: "[...]"}",
      "  sources_list: #{if present?(a.sources_list), do: "|\n#{indent(a.sources_list, 4)}", else: "[...]"}",
      "  conf: #{if present?(a.conf), do: "|\n#{indent(a.conf, 4)}", else: "[...]"}",
      "  add_apt_repo_match: #{if present?(a.add_apt_repo_match), do: a.add_apt_repo_match, else: "[...]"}"
    ]
    |> Enum.concat(tpl_sublist(a.disable_suites, "  disable_suites:"))
    |> Enum.join("\n")
  end

  # Resolv conf
  defp tpl_resolv_conf(nil) do
    "resolv_conf:\n  domain: [...]\n  nameservers:\n    - [...]\n  searchdomains:\n    - [...]\n  options: [...]"
  end

  defp tpl_resolv_conf(%{} = r) do
    [
      "resolv_conf:",
      "  domain: #{if present?(r.domain), do: r.domain, else: "[...]"}"
    ]
    |> Enum.concat(tpl_sublist(r.nameservers, "  nameservers:"))
    |> Enum.concat(tpl_sublist(r.searchdomains, "  searchdomains:"))
    |> Enum.concat(
      if is_map(r.options) and map_size(r.options) > 0 do
        opt_lines = Enum.map(r.options, fn {k, v} -> "    #{k}: #{v}" end)
        ["  options:" | opt_lines]
      else
        ["  options: [...]"]
      end
    )
    |> Enum.join("\n")
  end

  # Disk setup
  defp tpl_disk_setup([]) do
    "disk_setup:\n  /dev/sda:\n    table_type: [...]\n    layout: [...]\n    overwrite: [...]"
  end

  defp tpl_disk_setup(disks) when is_list(disks) do
    entries = Enum.map(disks, fn d ->
      [
        "  #{d.device}:",
        "    table_type: #{if present?(d.table_type), do: d.table_type, else: "[...]"}",
        "    layout: #{if d.layout != nil, do: Jason.encode!(d.layout), else: "[...]"}",
        "    overwrite: #{if d.overwrite != nil, do: d.overwrite, else: "[...]"}"
      ]
      |> Enum.join("\n")
    end)
    Enum.join(["disk_setup:" | entries], "\n")
  end

  # FS setup
  defp tpl_fs_setup([]) do
    "fs_setup:\n  - label: [...]\n    filesystem: [...]\n    device: [...]\n    partition: [...]\n    cmd: [...]\n    overwrite: [...]"
  end

  defp tpl_fs_setup(setups) when is_list(setups) do
    entries = Enum.map(setups, fn f ->
      [
        "  -",
        "    label: #{if present?(f.label), do: f.label, else: "[...]"}",
        "    filesystem: #{if present?(f.filesystem), do: f.filesystem, else: "[...]"}",
        "    device: #{if present?(f.device), do: f.device, else: "[...]"}",
        "    partition: #{if present?(f.partition), do: f.partition, else: "[...]"}",
        "    cmd: #{if present?(f.cmd), do: f.cmd, else: "[...]"}",
        "    overwrite: #{if f.overwrite != nil, do: f.overwrite, else: "[...]"}"
      ]
      |> Enum.join("\n")
    end)
    Enum.join(["fs_setup:" | entries], "\n")
  end

  # Mounts
  defp tpl_mounts([]) do
    "mounts:\n  - [...]"
  end

  defp tpl_mounts(entries) when is_list(entries) do
    rows = Enum.map(entries, fn m ->
      fields = [m.device, m.mountpoint, m.filesystem, m.options, m.dump, m.passno]
      |> Enum.reject(&is_nil/1)
      "  - [#{Enum.join(fields, ", ")}]"
    end)
    Enum.join(["mounts:" | rows], "\n")
  end

  # Swap
  defp tpl_swap(nil) do
    "swap:\n  filename: [...]\n  size: [...]\n  maxsize: [...]"
  end

  defp tpl_swap(%{} = s) do
    [
      "swap:",
      "  filename: #{if present?(s.filename), do: s.filename, else: "[...]"}",
      "  size: #{if s.size != nil, do: s.size, else: "[...]"}",
      "  maxsize: #{if s.maxsize != nil, do: s.maxsize, else: "[...]"}"
    ]
    |> Enum.join("\n")
  end

  # Growpart
  defp tpl_growpart(nil) do
    "growpart:\n  mode: [...]\n  devices:\n    - [...]\n  ignore_growroot_disabled: [...]"
  end

  defp tpl_growpart(%{} = g) do
    [
      "growpart:",
      "  mode: #{if present?(g.mode), do: g.mode, else: "[...]"}",
    ]
    |> Enum.concat(tpl_sublist(g.devices, "  devices:"))
    |> Enum.concat(["  ignore_growroot_disabled: #{if g.ignore_growroot_disabled != nil, do: g.ignore_growroot_disabled, else: "[...]"}"])
    |> Enum.join("\n")
  end

  # Phone home
  defp tpl_phone_home(nil) do
    "phone_home:\n  url: [...]\n  post: [...]\n  tries: [...]"
  end

  defp tpl_phone_home(%{} = ph) do
    [
      "phone_home:",
      "  url: #{if present?(ph.url), do: ph.url, else: "[...]"}",
      "  post: #{if ph.post != nil, do: ph.post, else: "[...]"}",
      "  tries: #{if ph.tries != nil, do: ph.tries, else: "[...]"}"
    ]
    |> Enum.join("\n")
  end

  # Power state
  defp tpl_power_state(nil) do
    "power_state:\n  mode: [...]\n  delay: [...]\n  message: [...]\n  timeout: [...]\n  condition: [...]"
  end

  defp tpl_power_state(%{} = p) do
    [
      "power_state:",
      "  mode: #{if present?(p.mode), do: p.mode, else: "[...]"}",
      "  delay: #{if present?(p.delay), do: p.delay, else: "[...]"}",
      "  message: #{if present?(p.message), do: "'#{p.message}'", else: "[...]"}",
      "  timeout: #{if p.timeout != nil, do: p.timeout, else: "[...]"}",
      "  condition: #{if present?(p.condition), do: p.condition, else: "[...]"}"
    ]
    |> Enum.join("\n")
  end

  # Helper: render a sub-list (with header) OR placeholder
  defp tpl_sublist(list, header) when is_list(list) and list != [] do
    [header | Enum.map(list, &"    - #{&1}")]
  end
  defp tpl_sublist(_, header), do: [header, "    - [...]"]

  defp present?(v), do: is_binary(v) and v != ""

  defp indent(text, n) do
    pad = String.duplicate(" ", n)
    text |> String.split("\n") |> Enum.map_join("\n", &(pad <> &1))
  end
end
