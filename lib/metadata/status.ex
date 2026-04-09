defmodule Metadata.Status do
  @moduledoc """
  System-wide introspection for IEx sessions.

  ## Live state

      Metadata.Status.all()            # full system snapshot
      Metadata.Status.tree()           # supervision tree with PIDs
      Metadata.Status.dhcp()           # DHCP listener counters + active handshakes
      Metadata.Status.tftp()           # TFTP listener counters + active transfers
      Metadata.Status.dhcp_sessions()  # every in-flight PXE handshake
      Metadata.Status.tftp_sessions()  # every in-flight file transfer
      Metadata.Status.repo()           # postgres connectivity

  ## History (completed sessions)

      Metadata.Status.dhcp_history()       # last 10 completed PXE handshakes
      Metadata.Status.dhcp_history(50)     # last 50
      Metadata.Status.tftp_history()       # last 10 completed transfers
      Metadata.Status.tftp_history(50)     # last 50
      Metadata.Status.http_history()       # last 10 HTTP requests
      Metadata.Status.http_history(50)     # last 50

  ## Searching history

      Metadata.History.find(Metadata.DHCP.History, fn e ->
        e.client_mac == "52:54:00:39:2B:A8"
      end)

      Metadata.History.find(Metadata.TFTP.History, fn e ->
        e.final_state == :timed_out
      end)

      Metadata.History.find(Metadata.HTTP.History, fn e ->
        e.status >= 400
      end)

      Metadata.History.find(Metadata.HTTP.History, fn e ->
        e.path =~ "/boot/"
      end)

  ## Full provisioning trace by MAC

      Metadata.Status.trace("52:54:00:39:2B:A8")
      Metadata.Provision.list_macs()

  ## Per-session inspection

      Metadata.DHCP.Session.status("52:54:00:39:2B:A8")  # by MAC (live only)
      Metadata.TFTP.Session.status(pid)                    # by PID (live only)

  ## Raw GenServer state

      :sys.get_state(Metadata.DHCP.Server)
      :sys.get_state(Metadata.TFTP.Server)

  ## Live tracing

      [s] = Metadata.TFTP.Session.list_active()
      :sys.trace(s.pid, true)   # prints every message to console

  """

  alias Metadata.History

  @doc "Full system snapshot: every subsystem, in-flight sessions, recent history."
  @spec all() :: map()
  def all do
    %{
      http_history:  http_history(),
      dhcp:          dhcp(),
      dhcp_sessions: dhcp_sessions(),
      dhcp_history:  dhcp_history(),
      tftp:          tftp(),
      tftp_sessions: tftp_sessions(),
      tftp_history:  tftp_history(),
      repo:          repo()
    }
  end

  @doc "DHCP listener status: counters, active session count."
  @spec dhcp() :: map()
  def dhcp do
    Metadata.DHCP.Server.status()
  rescue
    _ -> %{state: :unreachable}
  end

  @doc "All in-flight PXE handshakes with per-session state machines."
  @spec dhcp_sessions() :: list(map())
  def dhcp_sessions do
    Metadata.DHCP.Session.list_active()
  rescue
    _ -> []
  end

  @doc "Recent completed PXE handshakes from history. Default 10."
  @spec dhcp_history(non_neg_integer()) :: list(map())
  def dhcp_history(n \\ 10) do
    History.recent(Metadata.DHCP.History, n)
  rescue
    _ -> []
  end

  @doc "TFTP listener status: counters, loaded files, active session count."
  @spec tftp() :: map()
  def tftp do
    Metadata.TFTP.Server.status()
  rescue
    _ -> %{state: :unreachable}
  end

  @doc "All in-flight TFTP transfers with per-session progress."
  @spec tftp_sessions() :: list(map())
  def tftp_sessions do
    Metadata.TFTP.Session.list_active()
  rescue
    _ -> []
  end

  @doc "Recent completed TFTP transfers from history. Default 10."
  @spec tftp_history(non_neg_integer()) :: list(map())
  def tftp_history(n \\ 10) do
    History.recent(Metadata.TFTP.History, n)
  rescue
    _ -> []
  end

  @doc "Recent HTTP requests from history. Default 10."
  @spec http_history(non_neg_integer()) :: list(map())
  def http_history(n \\ 10) do
    History.recent(Metadata.HTTP.History, n)
  rescue
    _ -> []
  end

  @doc "Full provisioning timeline for a MAC, collated across DHCP, TFTP, and HTTP."
  @spec trace(binary()) :: any()
  def trace(mac) do
    Metadata.Provision.trace(mac)
  end

  @doc "Checks whether the Ecto repo is connected."
  @spec repo() :: map()
  def repo do
    case Ecto.Adapters.SQL.query(Metadata.Repo, "SELECT 1") do
      {:ok, _} -> %{state: :connected}
      {:error, reason} -> %{state: :error, reason: inspect(reason)}
    end
  rescue
    e -> %{state: :error, reason: Exception.message(e)}
  end

  @doc """
  Prints the supervision tree rooted at Metadata.Supervisor.

  Shows every process with its registered name, module, and PID.
  """
  @spec tree() :: :ok
  def tree do
    print_tree(Metadata.Supervisor, 0)
    :ok
  end

  defp print_tree(name, depth) when is_atom(name) do
    case Process.whereis(name) do
      nil ->
        indent(depth)
        IO.puts("#{name} ... not running")

      pid ->
        indent(depth)
        IO.puts("#{name} <#{inspect(pid)}>")
        print_children(pid, depth)
    end
  end

  defp print_tree(pid, depth) when is_pid(pid) do
    label = registered_name(pid) || inspect(pid)
    indent(depth)
    IO.puts("#{label} <#{inspect(pid)}>")
    print_children(pid, depth)
  end

  defp print_children(pid, depth) do
    case Supervisor.which_children(pid) do
      children when is_list(children) ->
        Enum.each(children, fn
          {id, child_pid, :supervisor, _mods} when is_pid(child_pid) ->
            label = registered_name(child_pid) || id
            indent(depth + 1)
            IO.puts("#{label} <#{inspect(child_pid)}>")
            print_children(child_pid, depth + 1)

          {id, child_pid, :worker, _mods} when is_pid(child_pid) ->
            label = registered_name(child_pid) || id
            indent(depth + 1)
            IO.puts("#{label} <#{inspect(child_pid)}>")

          {id, :restarting, type, _mods} ->
            indent(depth + 1)
            IO.puts("#{id} (#{type}, restarting)")

          {id, :undefined, type, _mods} ->
            indent(depth + 1)
            IO.puts("#{id} (#{type}, not started)")
        end)

      _ ->
        :ok
    end
  rescue
    _ -> :ok
  end

  defp registered_name(pid) do
    case Process.info(pid, :registered_name) do
      {:registered_name, name} when is_atom(name) -> name
      _ -> nil
    end
  end

  defp indent(depth) do
    IO.write(String.duplicate("  ", depth))
  end
end
