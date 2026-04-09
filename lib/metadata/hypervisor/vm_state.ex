defmodule Metadata.Hypervisor.VMState do
  @moduledoc "Maps virsh VM state strings to display labels and CSS classes."

  @states %{
    "running"      => %{display: "Running",   css_class: "running"},
    "paused"       => %{display: "Paused",    css_class: "paused"},
    "shut off"     => %{display: "Stopped",   css_class: "stopped"},
    "crashed"      => %{display: "Crashed",   css_class: "error"},
    "died"         => %{display: "Died",      css_class: "error"},
    "pmsuspended"  => %{display: "Suspended", css_class: "suspended"},
    "in shutdown"  => %{display: "Shutting Down", css_class: "paused"}
  }

  @doc """
  Returns a map with `:display` (human-readable label) and `:css_class`
  (appended to `status-` in the template) for the given raw virsh state string.
  """
  @spec normalize(String.t()) :: %{display: String.t(), css_class: String.t()}
  def normalize(state) when is_binary(state) do
    key = state |> String.trim() |> String.downcase()
    Map.get(@states, key, %{display: state, css_class: "unknown"})
  end

  def normalize(_), do: %{display: "Unknown", css_class: "unknown"}
end
