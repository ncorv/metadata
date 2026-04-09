defmodule Metadata.Provision.Gates do
  @moduledoc """
  Canonical definition of gate stages used throughout the provisioning pipeline.

  Gate stages are the points where `provision.start` calls back to the metadata
  service and blocks until released. They are used in:

  - The dashboard dropdown (LiveView assigns)
  - The Tracker GenServer (`check_gate/2`, `hold/2`)
  - The BootController (`/boot/gate`, `/boot/ipxe`)
  - The shell script (`gate_check "pre_download"`, etc.)

  This module defines them once and provides compile-time validation via the
  `__using__` macro, plus runtime helpers for conversion and validation.

  ## Usage

      use Metadata.Provision.Gates

  This imports:
  - `@gate_stages` ... the ordered keyword list of `{atom, label}` pairs
  - `valid_gate_stage?/1` ... validates a stage atom or string
  - `gate_stage_label/1` ... returns the human label for a stage
  - `gate_stage_options/0` ... returns `[{label, value_string}]` for HTML selects
  """

  @type stage() :: :ipxe | :pre_download | :pre_write | :pre_reboot

  @stages [
    ipxe:         "Before iPXE boot",
    pre_download: "Before image download",
    pre_write:    "Before disk write",
    pre_reboot:   "Before reboot (chroot window)"
  ]

  @stage_atoms Keyword.keys(@stages)

  @stage_strings Enum.map(@stage_atoms, &to_string/1)

  defmacro __using__(_opts) do
    stages = Macro.escape(@stages)
    stage_atoms = Macro.escape(@stage_atoms)

    quote do
      @gate_stages unquote(stages)
      @gate_stage_atoms unquote(stage_atoms)
    end
  end

  @doc "Ordered keyword list of `{atom, label}` pairs."
  @spec stages() :: [{stage(), String.t()}]
  def stages, do: @stages

  @doc "List of valid gate stage atoms."
  @spec stage_atoms() :: [stage()]
  def stage_atoms, do: @stage_atoms

  @doc "Returns true if the given atom or string is a valid gate stage."
  @spec valid?(atom() | String.t()) :: boolean()
  def valid?(stage) when is_atom(stage), do: stage in @stage_atoms
  def valid?(stage) when is_binary(stage), do: stage in @stage_strings
  def valid?(_), do: false

  @doc "Returns the human-readable label for a gate stage atom."
  @spec label(atom() | String.t()) :: String.t() | nil
  def label(stage) when is_atom(stage), do: Keyword.get(@stages, stage)

  def label(stage) when is_binary(stage) do
    case safe_to_atom(stage) do
      nil -> nil
      atom -> label(atom)
    end
  end

  @doc """
  Returns `[{label, value_string}]` for use in HTML `<select>` dropdowns.

  Includes an empty-string "Hold immediately" option at the top.
  """
  @spec select_options() :: [{String.t(), String.t()}]
  def select_options do
    [{"Hold immediately", ""} | Enum.map(@stages, fn {atom, label} -> {label, to_string(atom)} end)]
  end

  @doc """
  Safely converts a gate stage string to its atom.
  Returns `nil` if the string is not a valid gate stage.
  """
  @spec safe_to_atom(String.t() | atom()) :: stage() | nil
  def safe_to_atom(stage) when is_binary(stage) do
    if stage in @stage_strings do
      String.to_existing_atom(stage)
    else
      nil
    end
  end

  def safe_to_atom(stage) when is_atom(stage) do
    if stage in @stage_atoms, do: stage, else: nil
  end
end
