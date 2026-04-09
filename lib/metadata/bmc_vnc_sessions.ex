defmodule Metadata.BmcVncSessions do
  @moduledoc """
  ETS-backed token store mapping short-lived tokens to BMC KVM session data.

  Each session contains vendor, host, WebSocket port/path, cookies, and
  optional entry_token for VNC authentication.
  """

  require Logger

  @table :bmc_vnc_sessions

  @type session :: %{
          vendor: :supermicro | :asrock,
          host: String.t(),
          cookies: String.t(),
          auth_token: String.t() | nil,
          ws_port: non_neg_integer(),
          ws_path: String.t(),
          entry_token: String.t() | nil
        }

  @doc "Create the ETS table. Safe to call exactly once at application startup."
  @spec init() :: :ok
  def init do
    :ets.new(@table, [:named_table, :public, :set])
    :ok
  end

  @doc "Store a BMC KVM session under `token`."
  @spec put(String.t(), session()) :: :ok
  def put(token, session)
      when is_binary(token) and is_map(session) do
    :ets.insert(@table, {token, session})
    :ok
  end

  @doc "Look up a session by token. Returns `{:ok, session}` or `:error`."
  @spec get(String.t()) :: {:ok, session()} | :error
  def get(token) when is_binary(token) do
    case :ets.lookup(@table, token) do
      [{^token, session}] -> {:ok, session}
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
