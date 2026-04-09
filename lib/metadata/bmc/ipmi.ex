defmodule Metadata.BMC.IPMI do
  @moduledoc """
  IPMI BMC operator.

  Executes ipmitool commands against a bare metal host's BMC via lanplus.
  All commands are issued as a list of arguments to System.cmd/3 to prevent
  command injection ... never interpolate BMC credentials into shell strings.

  `ipmi_host` must be the IP address of the BMC. `bmc_username` and
  `bmc_password` are optional; ipmitool falls back to anonymous auth if omitted.

  `bmc_password` is stored as an EncryptedBinary and decrypts to a raw binary.
  `safe_string/1` normalises it to a printable string before passing to ipmitool.

  `System.cmd/3` raises `ErlangError` (`:enoent`) if the binary is not found on
  the system PATH. `run/2` wraps the call in `try/rescue` so callers always
  receive `{:ok, output}` or `{:error, reason}` ... never an uncaught exception.
  """

  @type bare_metal :: %{
          ipmi_host: String.t() | nil,
          bmc_username: String.t() | nil,
          bmc_password: binary() | nil
        }

  @type power_state :: String.t()

  @type diagnostic :: %{
          ipmitool_path: String.t() | nil,
          host_configured: boolean(),
          host: String.t() | nil,
          username_configured: boolean(),
          password_configured: boolean(),
          command_preview: String.t(),
          test_result: {:ok, String.t()} | {:error, String.t()}
        }

  # ---------------------------------------------------------------------------
  # Public API
  # ---------------------------------------------------------------------------

  @spec get_power_state(bare_metal()) :: {:ok, power_state()} | {:error, String.t()}
  def get_power_state(%{ipmi_host: host}) when host in [nil, ""],
    do: {:error, "No IPMI host configured"}

  def get_power_state(bare_metal) do
    case run(bare_metal, ["power", "status"]) do
      {:ok, output} -> {:ok, parse_power_state(output)}
      {:error, reason} -> {:error, reason}
    end
  end

  @spec power_action(bare_metal(), String.t()) :: :ok | {:error, String.t()}
  def power_action(%{ipmi_host: host}, _action) when host in [nil, ""],
    do: {:error, "No IPMI host configured"}

  def power_action(bare_metal, action) do
    case run(bare_metal, ["power", action]) do
      {:ok, _output} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @spec set_pxe_boot_once(bare_metal()) :: :ok | {:error, String.t()}
  def set_pxe_boot_once(%{ipmi_host: host}) when host in [nil, ""],
    do: {:error, "No IPMI host configured"}

  def set_pxe_boot_once(bare_metal) do
    case run(bare_metal, ["chassis", "bootdev", "pxe"]) do
      {:ok, _output} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Sends `mc reset cold` to the BMC, rebooting the management controller itself."
  @spec mc_reset_cold(bare_metal()) :: :ok | {:error, String.t()}
  def mc_reset_cold(%{ipmi_host: host}) when host in [nil, ""],
    do: {:error, "No IPMI host configured"}

  def mc_reset_cold(bare_metal) do
    case run(bare_metal, ["mc", "reset", "cold"]) do
      {:ok, _output} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @spec get_chassis_status(bare_metal()) :: {:ok, String.t()} | {:error, String.t()}
  def get_chassis_status(%{ipmi_host: host}) when host in [nil, ""],
    do: {:error, "No IPMI host configured"}

  def get_chassis_status(bare_metal), do: run(bare_metal, ["chassis", "status"])

  @spec get_sensors(bare_metal()) :: {:ok, String.t()} | {:error, String.t()}
  def get_sensors(%{ipmi_host: host}) when host in [nil, ""],
    do: {:error, "No IPMI host configured"}

  def get_sensors(bare_metal), do: run(bare_metal, ["sdr", "list"])

  @spec get_fru(bare_metal()) :: {:ok, String.t()} | {:error, String.t()}
  def get_fru(%{ipmi_host: host}) when host in [nil, ""],
    do: {:error, "No IPMI host configured"}

  def get_fru(bare_metal), do: run(bare_metal, ["fru", "print"])

  @spec get_sel(bare_metal()) :: {:ok, String.t()} | {:error, String.t()}
  def get_sel(%{ipmi_host: host}) when host in [nil, ""],
    do: {:error, "No IPMI host configured"}

  def get_sel(bare_metal), do: run(bare_metal, ["sel", "list"])

  @doc """
  Returns the exact ipmitool command that would be run for the given subcommand,
  with the password masked as `***`. Useful for displaying in the UI.

      iex> IPMI.command_preview(bare_metal, ["chassis", "status"])
      "ipmitool -I lanplus -H 192.168.1.1 -N 5000 -R 1 -U admin -P *** chassis status"
  """
  @spec command_preview(bare_metal(), [String.t()]) :: String.t()
  def command_preview(bare_metal, subcommand) do
    args = preview_base_args(bare_metal) ++ subcommand
    "ipmitool " <> Enum.join(args, " ")
  end

  @doc """
  Runs a step-by-step connectivity check and returns a diagnostic map.

  Checks whether `ipmitool` is installed, whether credentials are configured,
  shows the exact command that would be run (with password masked), and
  executes `chassis status` to test connectivity. Use the Diagnostics tab
  in the IPMI panel to surface this output.
  """
  @spec diagnose(bare_metal()) :: diagnostic()
  def diagnose(%{ipmi_host: host} = bare_metal) when host not in [nil, ""] do
    path = System.find_executable("ipmitool")

    test_result =
      if path do
        run(bare_metal, ["chassis", "status"])
      else
        {:error, "ipmitool binary not found in PATH ... install ipmitool on the server"}
      end

    %{
      ipmitool_path: path,
      host_configured: true,
      host: host,
      username_configured: bare_metal.bmc_username not in [nil, ""],
      password_configured: bare_metal.bmc_password not in [nil, ""],
      command_preview: build_command_preview(bare_metal),
      test_result: test_result
    }
  end

  def diagnose(bare_metal) do
    %{
      ipmitool_path: System.find_executable("ipmitool"),
      host_configured: false,
      host: nil,
      username_configured: bare_metal.bmc_username not in [nil, ""],
      password_configured: bare_metal.bmc_password not in [nil, ""],
      command_preview: "ipmitool  (no IPMI host configured)",
      test_result: {:error, "No IPMI host configured"}
    }
  end

  # ---------------------------------------------------------------------------
  # Private helpers
  # ---------------------------------------------------------------------------

  # Wrap System.cmd in try/rescue so :enoent (ipmitool not installed) and other
  # OS-level spawn failures surface as {:error, reason} rather than crashing
  # the calling Task and silently dropping the result.
  defp run(bare_metal, subcommand) do
    args = base_args(bare_metal) ++ subcommand

    try do
      case System.cmd("ipmitool", args, stderr_to_stdout: true) do
        {output, 0} -> {:ok, String.trim(output)}
        {output, code} -> {:error, "Exit #{code}: #{String.trim(output)}"}
      end
    rescue
      e in ErlangError ->
        case e.original do
          :enoent ->
            {:error, "ipmitool not found ... install ipmitool on the server"}

          reason ->
            {:error, "OS error spawning ipmitool: #{inspect(reason)}"}
        end
    end
  end

  # -N 5000  ... per-packet retry interval in milliseconds (default: 20000)
  # -R 1     ... max LAN request retries (default: 4)
  # Together these cap ipmitool's maximum blocking time to ~10s per command
  # instead of the default ~80s (4 retries × 20s).
  defp base_args(%{ipmi_host: host, bmc_username: user, bmc_password: pass}) do
    ["-I", "lanplus", "-H", host, "-N", "5000", "-R", "1"]
    |> maybe_append("-U", user)
    |> maybe_append("-P", safe_string(pass))
  end

  defp maybe_append(args, _flag, value) when value in [nil, ""], do: args
  defp maybe_append(args, flag, value), do: args ++ [flag, value]

  # bmc_password is stored as EncryptedBinary which decrypts to a raw binary.
  # to_string/1 converts it to a UTF-8 string suitable for ipmitool's -P flag.
  defp safe_string(nil), do: nil
  defp safe_string(value) when is_binary(value), do: to_string(value)

  defp preview_base_args(%{ipmi_host: host, bmc_username: user, bmc_password: pass}) do
    ["-I", "lanplus", "-H", host || "(not set)", "-N", "5000", "-R", "1"]
    |> maybe_append("-U", user)
    |> maybe_append("-P", if(pass not in [nil, ""], do: "***", else: nil))
  end

  defp build_command_preview(bare_metal),
    do: command_preview(bare_metal, ["chassis", "status"])

  defp parse_power_state(output) do
    output
    |> String.downcase()
    |> String.split()
    |> Enum.find_value("unknown", &parse_power_word/1)
  end

  defp parse_power_word("on"), do: "on"
  defp parse_power_word("off"), do: "off"
  defp parse_power_word(_), do: nil
end
