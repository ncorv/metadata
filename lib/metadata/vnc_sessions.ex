defmodule Metadata.VncSessions do
  @moduledoc """
  ETS-backed store that maps short-lived opaque tokens to VNC session
  parameters (hypervisor struct + VNC TCP port).

  A token is minted by the VM LiveView when the user opens the VNC panel
  and is deleted either when the LiveView terminates or when the
  WebSocket proxy handler finishes the session.

  The ETS table is created by `init/0` which is called from
  `Metadata.Application.start/2` before the supervisor tree starts,
  so the table is owned by the application master process and survives
  individual process crashes.
  """

  @table :vnc_sessions

  @doc "Create the ETS table. Safe to call exactly once at application startup."
  @spec init() :: :ok
  def init do
    :ets.new(@table, [:named_table, :public, :set])
    :ok
  end

  @doc "Store a VNC session under `token`."
  @spec put(String.t(), map(), non_neg_integer()) :: :ok
  def put(token, hypervisor, vnc_port)
      when is_binary(token) and is_map(hypervisor) and is_integer(vnc_port) do
    :ets.insert(@table, {token, hypervisor, vnc_port})
    :ok
  end

  @doc "Look up a session by token. Returns `{:ok, hypervisor, vnc_port}` or `:error`."
  @spec get(String.t()) :: {:ok, map(), non_neg_integer()} | :error
  def get(token) when is_binary(token) do
    case :ets.lookup(@table, token) do
      [{^token, hypervisor, vnc_port}] -> {:ok, hypervisor, vnc_port}
      [] -> :error
    end
  end

  def get(_), do: :error

  @doc "Remove a session. Safe to call with nil or a non-existent token."
  @spec delete(String.t() | nil) :: :ok
  def delete(token) when is_binary(token) do
    :ets.delete(@table, token)
    :ok
  end

  def delete(_), do: :ok
end
