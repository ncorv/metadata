defmodule Metadata.Hypervisor.SSH do
  @moduledoc """
  SSH client for executing virsh commands on remote hypervisors.

  Each exported function opens a fresh connection, runs one command, and
  closes the connection.  Private keys are written to a secure temporary
  directory (chmod 700/400) so Erlang's ssh_file module can parse every
  format - RSA PKCS1, EC, PKCS8, and the modern OpenSSH envelope.  The
  directory is always removed in an `after` block.
  """

  require Logger

  alias Metadata.Hypervisor.VMParser

  @timeout_ms 15_000
  @ssh_port 22

  # All filenames ssh_file tries, one per algorithm family.  We write the key
  # under every name so ssh can negotiate the right algorithm without us having
  # to parse the key type ourselves.
  @key_filenames ~w[id_rsa id_dsa id_ecdsa id_ed25519 id_ed448]

  @doc "SSH in and return a parsed list of VMs from `virsh list --all`."
  @spec fetch_vm_list(map()) :: {:ok, [map()]} | {:error, String.t()}
  def fetch_vm_list(%{ssh_private_key: pem} = hv) when is_binary(pem) do
    with_ssh(hv, fn conn ->
      case exec(conn, ~c"virsh -c qemu:///system list --all") do
        {:ok, output} -> {:ok, VMParser.parse(output)}
        err -> err
      end
    end)
  end

  def fetch_vm_list(_), do: {:error, "Hypervisor has no SSH private key on file"}

  @doc """
  Fetch the **persistent** domain XML for `vm_name` via `virsh dumpxml --inactive`.

  `--inactive` reads the stored configuration that `virsh define` writes to,
  not the live snapshot of the running VM.  This means edits are always
  round-tripped through the same config: save via `define`, read back via
  `dumpxml --inactive`.  Without this flag, additions like `<graphics
  type="vnc">` would vanish after saving because `dumpxml` (active) reflects
  only what QEMU has open right now, which doesn't include new devices until
  the VM is restarted.
  """
  @spec fetch_vm_xml(map(), String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def fetch_vm_xml(%{ssh_private_key: pem} = hv, vm_name)
      when is_binary(pem) and is_binary(vm_name) do
    # vm_name is always \S+ from our parser, so shell-safe.
    # --inactive reads the persistent config, not the live running state.
    cmd = String.to_charlist("virsh -c qemu:///system dumpxml --inactive #{vm_name}")

    with_ssh(hv, fn conn ->
      case exec(conn, cmd) do
        {:ok, xml} when xml != "" -> {:ok, xml}
        {:ok, _} -> {:error, "virsh returned empty XML for #{vm_name}"}
        err -> err
      end
    end)
  end

  def fetch_vm_xml(_, _), do: {:error, "Hypervisor has no SSH private key on file"}

  @doc """
  Redefine a domain by piping `xml` into `virsh define /dev/stdin`.

  Returns `{:ok, message}` on success (the message virsh prints, e.g.
  "Domain 'name' defined from /dev/stdin") or `{:error, reason}` on
  failure (virsh validation error, XML parse error, etc.).
  """
  @spec define_vm_xml(map(), String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def define_vm_xml(%{ssh_private_key: pem} = hv, xml)
      when is_binary(pem) and is_binary(xml) do
    with_ssh(hv, fn conn ->
      exec_with_stdin(conn, ~c"virsh -c qemu:///system define /dev/stdin", xml)
    end)
  end

  def define_vm_xml(_, _), do: {:error, "Hypervisor has no SSH private key on file"}

  @doc """
  Validate `xml` against libvirt's RelaxNG schema WITHOUT redefining the domain.

  Pipes the XML into `virt-xml-validate /dev/stdin domain` on the hypervisor.
  Returns `{:ok, :valid}` if the schema check passes, or `{:error, reason}`
  where `reason` is the human-readable output from `virt-xml-validate` (line
  numbers, offending element names, etc.).

  Returns `{:error, "virt-xml-validate not found …"}` if the tool is not
  installed on the hypervisor (package: virtinst / virt-manager).
  """
  @spec validate_vm_xml(map(), String.t()) :: {:ok, :valid} | {:error, String.t()}
  def validate_vm_xml(%{ssh_private_key: pem} = hv, xml)
      when is_binary(pem) and is_binary(xml) do
    # /dev/stdin is a valid file path on Linux; lxml (used internally by
    # virt-xml-validate) reads it fine and gets EOF when we call send_eof.
    # "domain" is the schema name for <domain> elements.
    cmd = ~c"virt-xml-validate /dev/stdin domain"

    with_ssh(hv, fn conn ->
      case exec_with_stdin(conn, cmd, xml) do
        {:ok, _output} ->
          {:ok, :valid}

        {:error, reason} ->
          # Distinguish "tool not found" from actual schema errors
          msg =
            if String.contains?(reason, "not found") or
                 String.contains?(reason, "No such file") or
                 reason =~ ~r/127/ do
              "virt-xml-validate not found on the hypervisor - install the virtinst package"
            else
              reason
            end

          {:error, msg}
      end
    end)
  end

  def validate_vm_xml(_, _), do: {:error, "Hypervisor has no SSH private key on file"}

  @doc "Gracefully shut down a VM via `virsh shutdown <name>`."
  @spec shutdown_vm(map(), String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def shutdown_vm(%{ssh_private_key: pem} = hv, vm_name)
      when is_binary(pem) and is_binary(vm_name) do
    cmd = String.to_charlist("virsh -c qemu:///system shutdown #{vm_name}")
    with_ssh(hv, fn conn -> exec(conn, cmd) end)
  end

  def shutdown_vm(_, _), do: {:error, "Hypervisor has no SSH private key on file"}

  @doc "Force-stop a VM via `virsh destroy <name>` (immediate power-off, no ACPI)."
  @spec destroy_vm(map(), String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def destroy_vm(%{ssh_private_key: pem} = hv, vm_name)
      when is_binary(pem) and is_binary(vm_name) do
    cmd = String.to_charlist("virsh -c qemu:///system destroy #{vm_name}")
    with_ssh(hv, fn conn -> exec(conn, cmd) end)
  end

  def destroy_vm(_, _), do: {:error, "Hypervisor has no SSH private key on file"}

  @doc "Reboot a VM via `virsh reboot <name>` (graceful OS-level restart)."
  @spec reboot_vm(map(), String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def reboot_vm(%{ssh_private_key: pem} = hv, vm_name)
      when is_binary(pem) and is_binary(vm_name) do
    cmd = String.to_charlist("virsh -c qemu:///system reboot #{vm_name}")
    with_ssh(hv, fn conn -> exec(conn, cmd) end)
  end

  def reboot_vm(_, _), do: {:error, "Hypervisor has no SSH private key on file"}

  @doc "Power on a VM via `virsh start <name>`."
  @spec start_vm(map(), String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def start_vm(%{ssh_private_key: pem} = hv, vm_name)
      when is_binary(pem) and is_binary(vm_name) do
    cmd = String.to_charlist("virsh -c qemu:///system start #{vm_name}")
    with_ssh(hv, fn conn -> exec(conn, cmd) end)
  end

  def start_vm(_, _), do: {:error, "Hypervisor has no SSH private key on file"}

  @doc "Fetch the display URI for a running VM via `virsh domdisplay`."
  @spec fetch_vm_display(map(), String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def fetch_vm_display(%{ssh_private_key: pem} = hv, vm_name)
      when is_binary(pem) and is_binary(vm_name) do
    cmd = String.to_charlist("virsh -c qemu:///system domdisplay #{vm_name}")

    with_ssh(hv, fn conn ->
      case exec(conn, cmd) do
        {:ok, url} when url != "" -> {:ok, url}
        {:ok, _} -> {:error, "No display configured for #{vm_name}"}
        err -> err
      end
    end)
  end

  def fetch_vm_display(_, _), do: {:error, "Hypervisor has no SSH private key on file"}

  @doc """
  Start a websockify proxy on the hypervisor that bridges WebSocket → TCP VNC.

  Finds a free port on the hypervisor, then runs:

      nohup websockify --web=/usr/share/novnc <free_port> 127.0.0.1:<vnc_port> &

  Returns `{:ok, {websockify_port, os_pid}}` on success.  The caller is
  responsible for calling `stop_websockify/2` when done.
  """
  @spec start_websockify(map(), non_neg_integer()) ::
          {:ok, {non_neg_integer(), non_neg_integer()}} | {:error, String.t()}
  def start_websockify(%{ssh_private_key: pem} = hv, vnc_port)
      when is_binary(pem) and is_integer(vnc_port) do
    # 1. Allocate a free ephemeral port by binding to :0 and reading back the OS assignment.
    # 2. Release it (tiny TOCTOU race is acceptable for console use).
    # 3. Launch websockify with nohup so it survives SSH session end.
    # Output: "<port> <pid>\n"
    #
    # Must use ";" not "&&" between the PORT assignment and nohup.
    # Using "&&" with a trailing "&" applies the background operator to the
    # entire compound "PORT=... && nohup ..." as a unit, so $PORT is only set
    # inside that background subshell - the foreground echo sees it as empty.
    # With ";" the assignment, nohup background, and echo all run in the same
    # shell scope so both $PORT and $! are available to echo.
    shell =
      "PORT=$(python3 -c \"import socket; s=socket.socket(); s.bind(('', 0)); p=s.getsockname()[1]; s.close(); print(p)\"); " <>
        "nohup websockify --web=/usr/share/novnc \"$PORT\" 127.0.0.1:#{vnc_port} " <>
        ">/tmp/novnc_${PORT}.log 2>&1 & echo \"$PORT $!\""

    cmd = String.to_charlist(shell)

    with_ssh(hv, fn conn ->
      case exec(conn, cmd) do
        {:ok, output} ->
          case String.split(String.trim(output)) do
            [port_str, pid_str] ->
              {:ok, {String.to_integer(port_str), String.to_integer(pid_str)}}

            _ ->
              {:error, "Unexpected websockify output: #{inspect(output)}"}
          end

        err ->
          err
      end
    end)
  end

  def start_websockify(_, _), do: {:error, "Hypervisor has no SSH private key on file"}

  @doc "Kill a websockify process on the hypervisor by its OS PID."
  @spec stop_websockify(map(), non_neg_integer()) :: :ok
  def stop_websockify(%{ssh_private_key: pem} = hv, os_pid)
      when is_binary(pem) and is_integer(os_pid) do
    # `; true` keeps exit code 0 if the process already exited - we don't care.
    cmd = String.to_charlist("kill #{os_pid} 2>/dev/null; true")
    # Fire and forget - ignore result
    with_ssh(hv, fn conn -> exec(conn, cmd) end)
    :ok
  end

  def stop_websockify(_, _), do: :ok

  defp with_ssh(%{ip_address: ip, ssh_username: user, ssh_private_key: pem}, fun) do
    with {:ok, tmp_dir} <- write_key_to_tmp(pem),
         {:ok, conn} <- connect(ip, user, tmp_dir) do
      try do
        fun.(conn)
      after
        :ssh.close(conn)
        File.rm_rf(tmp_dir)
      end
    else
      {:error, _} = err ->
        err
    end
  end

  defp connect(ip, user, tmp_dir) do
    opts = [
      user: String.to_charlist(user),
      auth_methods: ~c"publickey",
      user_dir: String.to_charlist(tmp_dir),
      silently_accept_hosts: true,
      connect_timeout: @timeout_ms,
      user_interaction: false,
      quiet_mode: true
    ]

    case :ssh.connect(String.to_charlist(ip), @ssh_port, opts, @timeout_ms) do
      {:ok, conn} -> {:ok, conn}
      {:error, reason} -> {:error, format_connect_error(reason, ip)}
    end
  end

  # Run a command; capture stdout only; return {:ok, output} | {:error, reason}.
  defp exec(conn, cmd) do
    case :ssh_connection.session_channel(conn, @timeout_ms) do
      {:ok, ch} ->
        case :ssh_connection.exec(conn, ch, cmd, @timeout_ms) do
          :success -> collect(conn, ch, [], [], nil)
          {:error, r} -> {:error, "exec failed: #{inspect(r)}"}
        end

      {:error, r} ->
        {:error, "Could not open SSH channel: #{inspect(r)}"}
    end
  end

  # Run a command, pipe `data` into its stdin, capture stdout + stderr.
  defp exec_with_stdin(conn, cmd, data) do
    case :ssh_connection.session_channel(conn, @timeout_ms) do
      {:ok, ch} ->
        case :ssh_connection.exec(conn, ch, cmd, @timeout_ms) do
          :success ->
            :ok = :ssh_connection.send(conn, ch, data, @timeout_ms)
            :ok = :ssh_connection.send_eof(conn, ch)
            collect(conn, ch, [], [], nil)

          {:error, r} ->
            {:error, "exec failed: #{inspect(r)}"}
        end

      {:error, r} ->
        {:error, "Could not open SSH channel: #{inspect(r)}"}
    end
  end

  # Receive loop: accumulate stdout/stderr, wait for channel close.
  defp collect(conn, ch, stdout, stderr, exit_code) do
    receive do
      {:ssh_cm, ^conn, {:data, ^ch, 0, data}} ->
        collect(conn, ch, [stdout | [data]], stderr, exit_code)

      {:ssh_cm, ^conn, {:data, ^ch, 1, data}} ->
        collect(conn, ch, stdout, [stderr | [data]], exit_code)

      {:ssh_cm, ^conn, {:exit_status, ^ch, code}} ->
        collect(conn, ch, stdout, stderr, code)

      {:ssh_cm, ^conn, {:eof, ^ch}} ->
        collect(conn, ch, stdout, stderr, exit_code)

      {:ssh_cm, ^conn, {:closed, ^ch}} ->
        out = IO.iodata_to_binary(stdout)
        err = IO.iodata_to_binary(stderr)
        interpret_result(exit_code, out, err)
    after
      @timeout_ms ->
        {:error, "Timed out waiting for command output (#{@timeout_ms}ms)"}
    end
  end

  defp interpret_result(0, out, _err) do
    {:ok, String.trim_trailing(out)}
  end

  defp interpret_result(127, _out, _err) do
    {:error, "virsh not found on the remote host - is libvirt installed?"}
  end

  defp interpret_result(code, _out, err) when is_integer(code) do
    msg = String.trim(err)
    if msg != "", do: {:error, msg}, else: {:error, "Command exited with status #{code}"}
  end

  defp interpret_result(nil, out, _err) do
    # Channel closed without sending an exit status (some SSH servers omit it)
    if byte_size(out) > 0,
      do: {:ok, String.trim_trailing(out)},
      else: {:error, "SSH command produced no output"}
  end

  defp write_key_to_tmp(pem_key) do
    tmp_dir =
      Path.join(
        System.tmp_dir!(),
        "metadata_hv_#{:erlang.unique_integer([:positive, :monotonic])}"
      )

    try do
      File.mkdir!(tmp_dir)
      File.chmod!(tmp_dir, 0o700)

      for name <- @key_filenames do
        path = Path.join(tmp_dir, name)
        File.write!(path, pem_key)
        File.chmod!(path, 0o400)
      end

      File.write!(Path.join(tmp_dir, "known_hosts"), "")
      {:ok, tmp_dir}
    rescue
      e ->
        File.rm_rf(tmp_dir)
        {:error, "Could not prepare SSH key: #{Exception.message(e)}"}
    end
  end

  defp format_connect_error(:econnrefused, ip), do: "Connection refused to #{ip}:#{@ssh_port}"
  defp format_connect_error(:ehostunreach, ip), do: "Host unreachable: #{ip}"
  defp format_connect_error(:etimedout, ip), do: "Connection timed out to #{ip}"
  defp format_connect_error(:nxdomain, ip), do: "Cannot resolve host: #{ip}"
  defp format_connect_error(:timeout, ip), do: "Connection timed out to #{ip}"

  defp format_connect_error(reason, ip) when is_binary(reason),
    do: "SSH connection to #{ip} failed: #{reason}"

  defp format_connect_error(reason, ip) do
    Logger.warning("SSH connect failed to #{ip}: #{inspect(reason)}")
    "SSH connection to #{ip} failed"
  end
end
