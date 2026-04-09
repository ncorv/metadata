defmodule Metadata.History do
  @moduledoc """
  Bounded ring buffer for completed session records.

  Used by DHCP and TFTP subsystems to retain post-mortem state from
  finished sessions. Each subsystem gets its own History process with
  a configurable max size (default 100).

  Usage from IEx:

      Metadata.History.recent(Metadata.DHCP.History)        # last 10
      Metadata.History.recent(Metadata.DHCP.History, 50)    # last 50
      Metadata.History.all(Metadata.DHCP.History)            # all entries
      Metadata.History.find(Metadata.DHCP.History, fn e -> e.client_mac == "52:54:00:39:2B:A8" end)
      Metadata.History.count(Metadata.DHCP.History)
      Metadata.History.clear(Metadata.DHCP.History)

  """

  use GenServer

  @type t() :: %__MODULE__{
    entries: :queue.queue(map()),
    count: non_neg_integer(),
    max: pos_integer()
  }

  defstruct entries: :queue.new(), count: 0, max: 100

  @type server() :: GenServer.server()

  # -- public API --

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    name = Keyword.fetch!(opts, :name)
    max  = Keyword.get(opts, :max, 100)
    GenServer.start_link(__MODULE__, max, name: name)
  end

  @doc "Record a completed session. Called by session processes on terminate."
  @spec record(server(), map()) :: :ok
  def record(server, entry) do
    GenServer.cast(server, {:record, entry})
  end

  @doc "Returns the most recent `n` entries (default 10), newest first."
  @spec recent(server(), non_neg_integer()) :: [map()]
  def recent(server, n \\ 10) do
    GenServer.call(server, {:recent, n})
  end

  @doc "Returns all entries in the buffer, newest first."
  @spec all(server()) :: [map()]
  def all(server) do
    GenServer.call(server, :all)
  end

  @doc "Returns entries matching the given predicate, newest first."
  @spec find(server(), (map() -> boolean())) :: [map()]
  def find(server, predicate) when is_function(predicate, 1) do
    GenServer.call(server, {:find, predicate})
  end

  @doc "Returns the number of entries in the buffer."
  @spec count(server()) :: non_neg_integer()
  def count(server) do
    GenServer.call(server, :count)
  end

  @doc "Removes entries matching the given predicate."
  @spec clear_for(server(), (map() -> boolean())) :: :ok
  def clear_for(server, predicate) when is_function(predicate, 1) do
    GenServer.cast(server, {:clear_for, predicate})
  end

  @doc "Clears all entries."
  @spec clear(server()) :: :ok
  def clear(server) do
    GenServer.cast(server, :clear)
  end

  # -- callbacks --

  @impl true
  def init(max) do
    {:ok, %__MODULE__{max: max}}
  end

  @impl true
  def handle_cast({:record, entry}, state) do
    stamped = Map.put(entry, :recorded_at, DateTime.utc_now())
    entries = :queue.in(stamped, state.entries)
    count   = state.count + 1

    {entries, count} =
      if count > state.max do
        {{:value, _}, trimmed} = :queue.out(entries)
        {trimmed, state.max}
      else
        {entries, count}
      end

    {:noreply, %{state | entries: entries, count: count}}
  end

  def handle_cast({:clear_for, predicate}, state) do
    kept =
      state.entries
      |> :queue.to_list()
      |> Enum.reject(predicate)

    {:noreply, %{state | entries: :queue.from_list(kept), count: length(kept)}}
  end

  def handle_cast(:clear, state) do
    {:noreply, %{state | entries: :queue.new(), count: 0}}
  end

  @impl true
  def handle_call({:recent, n}, _from, state) do
    result =
      state.entries
      |> :queue.to_list()
      |> Enum.reverse()
      |> Enum.take(n)

    {:reply, result, state}
  end

  def handle_call(:all, _from, state) do
    result =
      state.entries
      |> :queue.to_list()
      |> Enum.reverse()

    {:reply, result, state}
  end

  def handle_call({:find, predicate}, _from, state) do
    result =
      state.entries
      |> :queue.to_list()
      |> Enum.reverse()
      |> Enum.filter(predicate)

    {:reply, result, state}
  end

  def handle_call(:count, _from, state) do
    {:reply, state.count, state}
  end
end
