defmodule Metadata.Provision.Tracker do
  @moduledoc """
  Per-MAC provisioning lifecycle tracker.

  Maintains an explicit state machine through the full PXE → cloud-init
  lifecycle. One Tracker process exists per active provision, registered
  by normalized MAC in `Metadata.Provision.Registry`.

  ## State machine

      :idle → :pxe_discover → :pxe_offer → :pxe_ack → :tftp_boot →
      :ipxe_chain → :cloud_init → :provisioned → :rebooting →
      :cloud_init_target → :deployed

  Each stage has a defined **baton pass** ... one specific event that
  advances to the next stage. Everything else at that stage is a retry
  or irrelevant noise. The tracker counts retries and tracks how long
  it has been holding at each stage.

  Transitions only move forward. Receiving an event for an earlier stage
  is recorded but does not regress the state.

  ## IEx workflow

      # find the tracker
      pid = Metadata.Provision.Tracker.lookup("52:54:00:0f:1d:62")

      # see where it is, what it's waiting for, and how long it's been stuck
      Metadata.Provision.Tracker.status("52:54:00:0f:1d:62")
      # => %{stage: :cloud_init_target, waiting_for: "POST /boot/deployed",
      #       stuck_for_ms: 47230, attempts: 12, ...}

      # freeze mid-provision - events queue in mailbox, nothing processes
      :sys.suspend(pid)

      # inspect queued messages while frozen
      Process.info(pid, :messages)

      # inspect internal state
      :sys.get_state(pid)

      # fix code, recompile module, then resume
      :sys.resume(pid)

      # trace every message in real time
      :sys.trace(pid, true)

      # get a structured status report
      Metadata.Provision.Tracker.status("52:54:00:0f:1d:62")

      # list all active trackers
      Metadata.Provision.Tracker.list_active()

      # manually advance stage (for testing/debugging)
      Metadata.Provision.Tracker.force_stage(pid, :provisioned)

  """

  use GenServer
  require Logger

  alias Metadata.Net

  @stages [
    :idle,
    :pxe_discover,
    :pxe_offer,
    :pxe_ack,
    :tftp_boot,
    :ipxe_chain,
    :cloud_init,
    :provisioned,
    :rebooting,
    :cloud_init_target,
    :deployed
  ]

  @stage_index @stages |> Enum.with_index() |> Map.new()

  @baton_pass %{
    idle:               %{description: "DHCP DISCOVER from PXE client",          match: {:dhcp, :discover_received}},
    pxe_discover:       %{description: "DHCP OFFER sent to client",              match: {:dhcp, :offer_sent}},
    pxe_offer:          %{description: "DHCP ACK sent to client",                match: {:dhcp, :ack_sent}},
    pxe_ack:            %{description: "TFTP RRQ for boot file",                 match: {:tftp, :any}},
    tftp_boot:          %{description: "GET /boot/ipxe (iPXE chain request)",     match: {:http, "/boot/ipxe"}},
    ipxe_chain:         %{description: "GET /boot/userdata (cloud-init fetch)",   match: {:http, "/boot/userdata"}},
    cloud_init:         %{description: "POST /boot/provisioned (disk written)",   match: {:http, "/boot/provisioned"}},
    provisioned:        %{description: "second DHCP DISCOVER (target OS reboot)", match: {:dhcp, :discover_received}},
    rebooting:          %{description: "GET /meta-data (cloud-init on target)",   match: {:http, "/meta-data"}},
    cloud_init_target:  %{description: "POST /boot/deployed (cloud-init done)",   match: {:http, "/boot/deployed"}},
    deployed:           %{description: "terminal ... provision complete",           match: nil}
  }

  @type tracker_stage() ::
    :idle | :pxe_discover | :pxe_offer | :pxe_ack | :tftp_boot |
    :ipxe_chain | :cloud_init | :provisioned | :rebooting |
    :cloud_init_target | :deployed

  @type gate_state() :: :open | :held

  @type t() :: %__MODULE__{
    mac: String.t() | nil,
    normalized: String.t() | nil,
    topic: String.t() | nil,
    tftp_topics: [String.t()] | nil,
    started_at: DateTime.t() | nil,
    stage_entered_at: DateTime.t() | nil,
    stage: tracker_stage(),
    attempts: non_neg_integer(),
    events: [map()],
    transitions: [map()],
    gate: gate_state(),
    gate_at: DateTime.t() | nil,
    gate_stage: atom() | nil,
    gate_reason: String.t() | nil
  }

  defstruct [
    :mac,
    :normalized,
    :topic,
    :tftp_topics,
    :started_at,
    :stage_entered_at,
    stage: :idle,
    attempts: 0,
    events: [],
    transitions: [],
    gate: :open,
    gate_at: nil,
    gate_stage: nil,
    gate_reason: nil
  ]

  @doc "Start a tracker for the given MAC. Idempotent; returns existing if already running."
  @spec ensure_started(String.t()) :: {:ok, pid()} | {:error, term()}
  def ensure_started(mac) do
    normalized = Net.normalize_mac(mac)

    case lookup(normalized) do
      pid when is_pid(pid) ->
        {:ok, pid}

      nil ->
        DynamicSupervisor.start_child(
          Metadata.Provision.TrackerSupervisor,
          {__MODULE__, mac}
        )
    end
  end

  @spec start_link(String.t()) :: GenServer.on_start()
  def start_link(mac) do
    normalized = Net.normalize_mac(mac)
    GenServer.start_link(__MODULE__, mac, name: via(normalized))
  end

  def child_spec(mac) do
    normalized = Net.normalize_mac(mac)

    %{
      id: {__MODULE__, normalized},
      start: {__MODULE__, :start_link, [mac]},
      restart: :transient,
      type: :worker
    }
  end

  @doc "Lookup tracker PID by MAC (any format). Returns pid or nil."
  @spec lookup(String.t()) :: pid() | nil
  def lookup(mac) do
    normalized = Net.normalize_mac(mac)

    case Registry.lookup(Metadata.Provision.Registry, normalized) do
      [{pid, _}] -> pid
      _ -> nil
    end
  end

  @doc "Get structured status of a tracker by MAC or PID."
  @spec status(pid() | String.t()) :: map() | nil
  def status(pid) when is_pid(pid), do: GenServer.call(pid, :status)

  def status(mac) when is_binary(mac) do
    case lookup(mac) do
      pid when is_pid(pid) -> GenServer.call(pid, :status)
      nil -> nil
    end
  end

  @doc "List all active trackers with their status."
  @spec list_active() :: [map()]
  def list_active do
    Metadata.Provision.TrackerSupervisor
    |> DynamicSupervisor.which_children()
    |> Enum.flat_map(fn
      {_, pid, :worker, _} when is_pid(pid) ->
        try do
          [GenServer.call(pid, :status)]
        catch
          :exit, _ -> []
        end

      _ ->
        []
    end)
  end

  @doc "Force a stage transition from IEx. Skips forward-only validation."
  def force_stage(pid, stage) when is_pid(pid) and is_atom(stage) do
    GenServer.call(pid, {:force_stage, stage})
  end

  def force_stage(mac, stage) when is_binary(mac) do
    case lookup(mac) do
      pid when is_pid(pid) -> force_stage(pid, stage)
      nil -> {:error, :not_found}
    end
  end

  @doc "Inject a synthetic event from IEx for testing."
  def inject_event(pid, event_map) when is_pid(pid) and is_map(event_map) do
    GenServer.cast(pid, {:inject_event, event_map})
  end

  @doc "Returns the ordered list of valid stages."
  @spec stages() :: [tracker_stage()]
  def stages, do: @stages

  @doc "Returns the baton pass definitions for all stages."
  def baton_passes, do: @baton_pass

  @doc "Returns the baton pass definition for a specific stage."
  def baton_for(stage), do: Map.get(@baton_pass, stage)

  @doc "Set gate to :held. Options: :stage (atom), :reason (string)."
  @spec hold(String.t(), keyword()) :: :ok | {:error, :not_found}
  def hold(mac, opts \\ []) when is_binary(mac) do
    case lookup(mac) do
      pid when is_pid(pid) -> GenServer.call(pid, {:set_gate, :held, opts})
      nil -> {:error, :not_found}
    end
  end

  @doc "Clear gate ... set to :open."
  @spec resume(String.t()) :: :ok | {:error, :not_found}
  def resume(mac) when is_binary(mac) do
    case lookup(mac) do
      pid when is_pid(pid) -> GenServer.call(pid, {:set_gate, :open, []})
      nil -> {:error, :not_found}
    end
  end

  @doc "Check gate for a given stage. Returns :proceed or {:hold, reason}."
  @spec check_gate(String.t(), String.t()) :: :proceed | {:hold, String.t()}
  def check_gate(mac, stage) when is_binary(mac) do
    case lookup(mac) do
      pid when is_pid(pid) -> GenServer.call(pid, {:check_gate, stage})
      nil -> :proceed  # no tracker = proceed (safety default)
    end
  end

  @doc "Get gate status for a MAC."
  def gate_status(mac) when is_binary(mac) do
    case lookup(mac) do
      pid when is_pid(pid) -> GenServer.call(pid, :gate_status)
      nil -> nil
    end
  end

  @impl true
  def init(mac) do
    normalized = Net.normalize_mac(mac)
    formatted = Net.format_mac(normalized)
    topic = "provision:#{normalized}"

    # subscribe to MAC-based PubSub topic
    Phoenix.PubSub.subscribe(Metadata.PubSub, topic)

    # subscribe to TFTP IP-based topics (from DHCP history)
    tftp_topics = subscribe_tftp_topics(formatted)

    now = DateTime.utc_now()
    Logger.info("Provision tracker started for #{formatted}")

    state = %__MODULE__{
      mac: formatted,
      normalized: normalized,
      topic: topic,
      tftp_topics: tftp_topics,
      started_at: now,
      stage_entered_at: now
    }

    # check if instance already has a status in DB and fast-forward
    state = recover_stage_from_db(state, mac)

    {:ok, state}
  end

  @impl true
  def handle_call(:status, _from, state) do
    now = DateTime.utc_now()
    stuck_for_ms = DateTime.diff(now, state.stage_entered_at, :millisecond)
    baton = Map.get(@baton_pass, state.stage, %{})

    reply = %{
      pid: self(),
      mac: state.mac,
      stage: state.stage,
      waiting_for: Map.get(baton, :description, "nothing ... terminal"),
      stuck_for_ms: stuck_for_ms,
      attempts: state.attempts,
      started_at: state.started_at,
      stage_entered_at: state.stage_entered_at,
      event_count: length(state.events),
      transitions: Enum.reverse(state.transitions),
      last_events: state.events |> Enum.take(10) |> Enum.reverse(),
      gate: state.gate,
      gate_stage: state.gate_stage,
      gate_reason: state.gate_reason
    }

    {:reply, reply, state}
  end

  def handle_call({:force_stage, stage}, _from, state) do
    old = state.stage
    now = DateTime.utc_now()

    transition = %{
      from: old,
      to: stage,
      forced: true,
      at: now
    }

    state = %{state |
      stage: stage,
      stage_entered_at: now,
      attempts: 0,
      transitions: [transition | state.transitions]
    }

    Logger.info("Provision #{state.mac} FORCED #{old} → #{stage}")

    {:reply, {:ok, old, stage}, state}
  end

  def handle_call({:check_gate, stage}, _from, state) do
    # Record the check-in as an event
    event = %{
      type: :gate_check,
      stage: stage,
      received_at: DateTime.utc_now()
    }

    state = %{state | events: [event | state.events]}

    result =
      cond do
        state.gate == :open -> :proceed
        state.gate_stage == nil -> {:hold, state.gate_reason || "operator hold"}
        to_string(state.gate_stage) == to_string(stage) -> {:hold, state.gate_reason || "held at #{stage}"}
        true -> :proceed
      end

    {:reply, result, state}
  end

  def handle_call({:set_gate, :held, opts}, _from, state) do
    stage = Keyword.get(opts, :stage)
    reason = Keyword.get(opts, :reason)

    state = %{state |
      gate: :held,
      gate_at: DateTime.utc_now(),
      gate_stage: stage,
      gate_reason: reason
    }

    Logger.info("Provision #{state.mac} gate HELD#{if stage, do: " at #{stage}", else: ""}")

    Phoenix.PubSub.broadcast(
      Metadata.PubSub,
      state.topic,
      {:provision_event, %{subsystem: :gate, event: :held, stage: stage, reason: reason, timestamp: DateTime.utc_now()}}
    )

    {:reply, :ok, state}
  end

  def handle_call({:set_gate, :open, _opts}, _from, state) do
    state = %{state | gate: :open, gate_at: nil, gate_stage: nil, gate_reason: nil}

    Logger.info("Provision #{state.mac} gate RELEASED")

    Phoenix.PubSub.broadcast(
      Metadata.PubSub,
      state.topic,
      {:provision_event, %{subsystem: :gate, event: :released, timestamp: DateTime.utc_now()}}
    )

    {:reply, :ok, state}
  end

  def handle_call(:gate_status, _from, state) do
    reply = %{
      gate: state.gate,
      gate_at: state.gate_at,
      gate_stage: state.gate_stage,
      gate_reason: state.gate_reason
    }

    {:reply, reply, state}
  end

  @impl true
  def handle_info({:provision_event, payload}, state) do
    # record every event regardless of stage change
    event_record = Map.put(payload, :received_at, DateTime.utc_now())
    state = %{state | events: [event_record | state.events]}

    # determine if this event implies a stage change (stage-aware)
    candidate = classify_event(payload, state.stage)

    # check if this event matches the baton pass for the current stage
    state = count_attempt_if_relevant(state, payload)

    state = maybe_advance(state, candidate, payload)

    # An already-deployed server that PXE boots will recover to :deployed on init.
    # Once it receives the /boot/ipxe response (which returns a disk-boot script),
    # it has its instructions and we can clean up the tracker.
    if state.stage == :deployed and ipxe_request?(payload) do
      Logger.info("Provision #{state.mac} at :deployed served disk-boot iPXE script ... stopping tracker")
      {:stop, :normal, state}
    else
      {:noreply, state}
    end
  end

  def handle_info({:provision_complete, _mac}, state) do
    state = maybe_advance(state, :deployed, %{event: :provision_complete})

    Logger.info("Provision #{state.mac} reached :deployed ... tracker will stop")
    {:stop, :normal, state}
  end

  def handle_info(_msg, state), do: {:noreply, state}

  @impl true
  def handle_cast({:inject_event, event_map}, state) do
    event_record = Map.merge(event_map, %{received_at: DateTime.utc_now(), injected: true})
    state = %{state | events: [event_record | state.events]}

    state = count_attempt_if_relevant(state, event_map)

    candidate = classify_event(event_map, state.stage)
    state = maybe_advance(state, candidate, event_map)

    {:noreply, state}
  end

  @impl true
  def terminate(reason, state) do
    # explicit unsubscribe ... belt-and-suspenders alongside process-death auto-cleanup
    Phoenix.PubSub.unsubscribe(Metadata.PubSub, state.topic)

    Enum.each(state.tftp_topics || [], fn t ->
      Phoenix.PubSub.unsubscribe(Metadata.PubSub, t)
    end)

    Logger.info(
      "Provision tracker #{state.mac} terminating in stage #{state.stage} " <>
        "(#{state.attempts} attempts at current stage, #{inspect(reason)})"
    )

    :ok
  rescue
    _ -> :ok
  end

  defp ipxe_request?(%{subsystem: :http, event: event}) when is_binary(event),
    do: String.contains?(event, "/boot/ipxe")

  defp ipxe_request?(_), do: false

  defp maybe_advance(state, nil, _payload), do: state

  defp maybe_advance(state, candidate, _payload) do
    current_idx = Map.fetch!(@stage_index, state.stage)
    candidate_idx = Map.get(@stage_index, candidate)

    if candidate_idx && candidate_idx > current_idx do
      now = DateTime.utc_now()
      held_for_ms = DateTime.diff(now, state.stage_entered_at, :millisecond)

      transition = %{
        from: state.stage,
        to: candidate,
        at: now,
        held_for_ms: held_for_ms,
        attempts_at_stage: state.attempts
      }

      Logger.info(
        "Provision #{state.mac} #{state.stage} → #{candidate} " <>
          "(held #{held_for_ms}ms, #{state.attempts} attempts)"
      )

      %{state |
        stage: candidate,
        stage_entered_at: now,
        attempts: 0,
        transitions: [transition | state.transitions]
      }
    else
      # event from an earlier or same stage ... record it but don't regress
      state
    end
  end

  # An "attempt" is any event that arrives while we're at a stage and
  # is classified to the SAME stage. This means the external system is
  # retrying the same thing. Events classified to earlier or later stages,
  # or unclassified events, don't count as attempts.
  defp count_attempt_if_relevant(state, payload) do
    candidate = classify_event(payload, state.stage)

    if candidate == state.stage do
      %{state | attempts: state.attempts + 1}
    else
      state
    end
  end

  # classify_event/2 maps an incoming event to the tracker stage it is
  # "evidence of" having reached. The second argument (current_stage) is
  # used to disambiguate events that mean different things at different
  # points in the lifecycle:
  #
  #   DHCP DISCOVER  before :provisioned  → first PXE discover  (:pxe_discover)
  #   DHCP DISCOVER  at/after :provisioned → target OS reboot    (:rebooting)
  #
  #   GET /meta-data before :rebooting    → Alpine cloud-init   (:cloud_init)
  #   GET /meta-data at/after :rebooting  → target cloud-init   (:cloud_init_target)

  defp classify_event(%{subsystem: :dhcp, event: event}, current_stage) do
    current_idx = Map.get(@stage_index, current_stage, 0)
    provisioned_idx = @stage_index[:provisioned]

    case event do
      :discover_received ->
        if current_idx >= provisioned_idx, do: :rebooting, else: :pxe_discover

      :offer_sent -> :pxe_offer
      :ack_sent   -> :pxe_ack
      _           -> nil
    end
  end

  defp classify_event(%{subsystem: :tftp}, _current_stage) do
    :tftp_boot
  end

  defp classify_event(%{subsystem: :http, event: event}, current_stage) when is_binary(event) do
    classify_http_event(event, current_stage)
  end

  defp classify_event(_, _), do: nil

  defp classify_http_event(event, current_stage) do
    current_idx   = Map.get(@stage_index, current_stage, 0)
    rebooting_idx = @stage_index[:rebooting]

    cond do
      String.contains?(event, "/boot/ipxe")        -> :ipxe_chain
      String.contains?(event, "/boot/config")      -> :ipxe_chain
      String.contains?(event, "/boot/userdata")    -> :cloud_init
      String.contains?(event, "/meta-data")        ->
        # Before :rebooting → Alpine cloud-init phase.
        # At/after :rebooting → target OS cloud-init phase.
        if current_idx >= rebooting_idx, do: :cloud_init_target, else: :cloud_init
      String.contains?(event, "/vendor-data")      -> :cloud_init
      String.contains?(event, "/network-config")   -> :cloud_init
      String.contains?(event, "/boot/provisioned") -> :provisioned
      String.contains?(event, "/boot/deployed")    -> :deployed
      true -> nil
    end
  end

  defp recover_stage_from_db(state, mac) do
    case Metadata.Instances.get_instance(mac) do
      %{status: "deployed"} -> force_recover(state, :deployed)
      %{status: "provisioned"} -> force_recover(state, :provisioned)
      _ -> state
    end
  rescue
    _ -> state
  catch
    :exit, _ -> state
  end

  defp force_recover(state, stage) do
    now = DateTime.utc_now()
    transition = %{from: state.stage, to: stage, at: now, reason: :db_recovery}
    %{state | stage: stage, stage_entered_at: now, attempts: 0, transitions: [transition | state.transitions]}
  end

  defp subscribe_tftp_topics(formatted_mac) do
    ips =
      Metadata.History.find(Metadata.DHCP.History, fn e ->
        e.client_mac == formatted_mac
      end)
      |> Enum.map(&Map.get(&1, :client_ip))
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    Enum.each(ips, fn ip ->
      Phoenix.PubSub.subscribe(Metadata.PubSub, "provision:tftp:#{ip}")
    end)

    Enum.map(ips, &"provision:tftp:#{&1}")
  end

  defp via(normalized), do: {:via, Registry, {Metadata.Provision.Registry, normalized}}
end
