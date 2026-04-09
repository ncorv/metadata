defmodule MetadataWeb.BareMetalLive.IPMIPanel do
  @moduledoc """
  LiveComponent for the IPMI control panel on the bare metal show page.

  Every tab shows the exact `ipmitool` command being run (password masked) and
  streams the result into a dark terminal-style window. State for each panel is
  a discriminated map:

      :idle
      | %{cmd: String.t(), status: :running}
      | %{cmd: String.t(), status: :ok,    output: String.t()}
      | %{cmd: String.t(), status: :error, output: String.t()}

  Power state uses the same shape but with `:state` instead of `:output`:

      %{cmd: String.t(), status: :running}
      | %{cmd: String.t(), status: :ok,    state: String.t()}
      | %{cmd: String.t(), status: :error, reason: String.t()}

  LiveComponents share the parent LiveView's process, so `handle_info` is never
  called on a component. All async results arrive via `Phoenix.LiveView.send_update/3`,
  which invokes `update/2` on this component directly.
  """

  use MetadataWeb, :live_component

  alias Metadata.BMC.IPMI

  @tabs ["power", "chassis", "sensors", "fru", "sel", "diag"]

  # ---------------------------------------------------------------------------
  # Update ... initial mount
  # ---------------------------------------------------------------------------

  @impl true
  def update(%{bare_metal: bare_metal, id: id} = assigns, socket) do
    socket =
      socket
      |> assign(assigns)
      |> assign(:tabs, @tabs)
      |> assign(:active_tab, "power")
      |> assign(:power_state, running_state(bare_metal, ["power", "status"]))
      |> assign(:chassis_status, :idle)
      |> assign(:sensors, :idle)
      |> assign(:fru, :idle)
      |> assign(:sel, :idle)
      |> assign(:diag, :idle)
      |> assign(:bmc_busy, false)
      |> assign(:bmc_error, nil)

    lv_pid = self()

    Task.start(fn ->
      result = IPMI.get_power_state(bare_metal)
      Phoenix.LiveView.send_update(lv_pid, __MODULE__, id: id, power_state_result: result)
    end)

    {:ok, socket}
  end

  # ---------------------------------------------------------------------------
  # Update ... async result callbacks (called via send_update from tasks)
  # ---------------------------------------------------------------------------

  def update(%{power_state_result: result}, socket) do
    prev = socket.assigns.power_state

    next =
      case result do
        {:ok, state} -> Map.merge(prev, %{status: :ok, state: state})
        {:error, reason} -> Map.merge(prev, %{status: :error, reason: reason})
      end

    {:ok, assign(socket, :power_state, next)}
  end

  def update(%{chassis_result: result}, socket) do
    {:ok, assign(socket, :chassis_status, merge_tab_result(socket.assigns.chassis_status, result))}
  end

  def update(%{sensors_result: result}, socket) do
    {:ok, assign(socket, :sensors, merge_tab_result(socket.assigns.sensors, result))}
  end

  def update(%{fru_result: result}, socket) do
    {:ok, assign(socket, :fru, merge_tab_result(socket.assigns.fru, result))}
  end

  def update(%{sel_result: result}, socket) do
    {:ok, assign(socket, :sel, merge_tab_result(socket.assigns.sel, result))}
  end

  def update(%{diag_result: result}, socket) do
    {:ok, assign(socket, :diag, {:ok, result})}
  end

  def update(%{bmc_result: :ok}, socket) do
    id = socket.assigns.id
    bare_metal = socket.assigns.bare_metal
    lv_pid = self()

    Task.start(fn ->
      Process.sleep(1_500)
      result = IPMI.get_power_state(bare_metal)
      Phoenix.LiveView.send_update(lv_pid, __MODULE__, id: id, bmc_busy: false)
      Phoenix.LiveView.send_update(lv_pid, __MODULE__, id: id, power_state_result: result)
    end)

    {:ok, assign(socket, :power_state, running_state(bare_metal, ["power", "status"]))}
  end

  def update(%{bmc_result: {:error, reason}}, socket) do
    {:ok, socket |> assign(:bmc_busy, false) |> assign(:bmc_error, reason)}
  end

  def update(%{bmc_busy: busy}, socket) do
    {:ok, assign(socket, :bmc_busy, busy)}
  end

  # ---------------------------------------------------------------------------
  # Events
  # ---------------------------------------------------------------------------

  @impl true
  def handle_event("switch_tab", %{"tab" => tab}, socket) when tab in @tabs do
    socket = assign(socket, :active_tab, tab)
    {:noreply, maybe_load_tab(socket, tab)}
  end

  def handle_event("switch_tab", _, socket), do: {:noreply, socket}

  def handle_event("refresh_power", _, socket) do
    id = socket.assigns.id
    bare_metal = socket.assigns.bare_metal
    lv_pid = self()

    Task.start(fn ->
      result = IPMI.get_power_state(bare_metal)
      Phoenix.LiveView.send_update(lv_pid, __MODULE__, id: id, power_state_result: result)
    end)

    {:noreply, assign(socket, :power_state, running_state(bare_metal, ["power", "status"]))}
  end

  def handle_event("power_action", %{"action" => action}, socket) do
    id = socket.assigns.id
    bare_metal = socket.assigns.bare_metal
    lv_pid = self()

    Task.start(fn ->
      result = IPMI.power_action(bare_metal, action)
      Phoenix.LiveView.send_update(lv_pid, __MODULE__, id: id, bmc_result: result)
    end)

    {:noreply, socket |> assign(:bmc_busy, true) |> assign(:bmc_error, nil)}
  end

  def handle_event("pxe_boot_once", _, socket) do
    id = socket.assigns.id
    bare_metal = socket.assigns.bare_metal
    lv_pid = self()

    Task.start(fn ->
      result = IPMI.set_pxe_boot_once(bare_metal)
      Phoenix.LiveView.send_update(lv_pid, __MODULE__, id: id, bmc_result: result)
    end)

    {:noreply, socket |> assign(:bmc_busy, true) |> assign(:bmc_error, nil)}
  end

  def handle_event("mc_reset_cold", _, socket) do
    id = socket.assigns.id
    bare_metal = socket.assigns.bare_metal
    lv_pid = self()

    Task.start(fn ->
      result = IPMI.mc_reset_cold(bare_metal)
      Phoenix.LiveView.send_update(lv_pid, __MODULE__, id: id, bmc_result: result)
    end)

    {:noreply, socket |> assign(:bmc_busy, true) |> assign(:bmc_error, nil)}
  end

  def handle_event("refresh_tab", %{"tab" => tab}, socket) do
    {:noreply, force_load_tab(socket, tab)}
  end

  def handle_event("run_diagnostics", _, socket) do
    {:noreply, force_load_tab(socket, "diag")}
  end

  # ---------------------------------------------------------------------------
  # Private helpers
  # ---------------------------------------------------------------------------

  defp running_state(bare_metal, subcommand),
    do: %{cmd: IPMI.command_preview(bare_metal, subcommand), status: :running}

  defp merge_tab_result(%{cmd: cmd}, {:ok, output}),
    do: %{cmd: cmd, status: :ok, output: output}

  defp merge_tab_result(%{cmd: cmd}, {:error, reason}),
    do: %{cmd: cmd, status: :error, output: reason}

  # fallback if result arrives before state was set (shouldn't happen)
  defp merge_tab_result(:idle, result),
    do: merge_tab_result(%{cmd: "ipmitool …"}, result)

  defp maybe_load_tab(socket, "chassis") when socket.assigns.chassis_status == :idle,
    do: force_load_tab(socket, "chassis")

  defp maybe_load_tab(socket, "sensors") when socket.assigns.sensors == :idle,
    do: force_load_tab(socket, "sensors")

  defp maybe_load_tab(socket, "fru") when socket.assigns.fru == :idle,
    do: force_load_tab(socket, "fru")

  defp maybe_load_tab(socket, "sel") when socket.assigns.sel == :idle,
    do: force_load_tab(socket, "sel")

  defp maybe_load_tab(socket, "diag") when socket.assigns.diag == :idle,
    do: force_load_tab(socket, "diag")

  defp maybe_load_tab(socket, _tab), do: socket

  defp force_load_tab(socket, "chassis") do
    id = socket.assigns.id
    bare_metal = socket.assigns.bare_metal
    state = running_state(bare_metal, ["chassis", "status"])
    lv_pid = self()

    Task.start(fn ->
      result = IPMI.get_chassis_status(bare_metal)
      Phoenix.LiveView.send_update(lv_pid, __MODULE__, id: id, chassis_result: result)
    end)

    assign(socket, :chassis_status, state)
  end

  defp force_load_tab(socket, "sensors") do
    id = socket.assigns.id
    bare_metal = socket.assigns.bare_metal
    state = running_state(bare_metal, ["sdr", "list"])
    lv_pid = self()

    Task.start(fn ->
      result = IPMI.get_sensors(bare_metal)
      Phoenix.LiveView.send_update(lv_pid, __MODULE__, id: id, sensors_result: result)
    end)

    assign(socket, :sensors, state)
  end

  defp force_load_tab(socket, "fru") do
    id = socket.assigns.id
    bare_metal = socket.assigns.bare_metal
    state = running_state(bare_metal, ["fru", "print"])
    lv_pid = self()

    Task.start(fn ->
      result = IPMI.get_fru(bare_metal)
      Phoenix.LiveView.send_update(lv_pid, __MODULE__, id: id, fru_result: result)
    end)

    assign(socket, :fru, state)
  end

  defp force_load_tab(socket, "sel") do
    id = socket.assigns.id
    bare_metal = socket.assigns.bare_metal
    state = running_state(bare_metal, ["sel", "list"])
    lv_pid = self()

    Task.start(fn ->
      result = IPMI.get_sel(bare_metal)
      Phoenix.LiveView.send_update(lv_pid, __MODULE__, id: id, sel_result: result)
    end)

    assign(socket, :sel, state)
  end

  defp force_load_tab(socket, "diag") do
    id = socket.assigns.id
    bare_metal = socket.assigns.bare_metal
    lv_pid = self()

    Task.start(fn ->
      result =
        try do
          IPMI.diagnose(bare_metal)
        rescue
          e ->
            %{
              ipmitool_path: nil,
              host_configured: false,
              host: nil,
              username_configured: false,
              password_configured: false,
              command_preview: "(crashed)",
              test_result: {:error, "Diagnostics crashed: #{Exception.message(e)}"}
            }
        end

      Phoenix.LiveView.send_update(lv_pid, __MODULE__, id: id, diag_result: result)
    end)

    assign(socket, :diag, :loading)
  end

  defp force_load_tab(socket, _tab), do: socket

  @power_state_colors %{
    "on" => "#22c55e",
    "off" => "#9ca3af"
  }

  defp power_state_color(state),
    do: Map.get(@power_state_colors, String.downcase(state), "#f59e0b")


  # ---------------------------------------------------------------------------
  # Render ... power tab
  # ---------------------------------------------------------------------------

  defp render_power_tab(assigns) do
    cmd_text =
      case assigns.power_state do
        %{cmd: c} -> c
        _ -> "ipmitool …"
      end

    assigns = assign(assigns, :cmd_text, cmd_text)

    ~H"""
    <div>
      {render_cmd_bar(assigns)}
      <div style="display: flex; align-items: center; gap: 1rem; margin: 1rem 0 1.5rem;">
        <span style="font-weight: 500;">Power State:</span>
        {render_power_state(assigns)}
        <button
          class="btn btn-outline btn-sm"
          phx-click="refresh_power"
          phx-target={@myself}
          disabled={match?(%{status: :running}, @power_state) or @bmc_busy}
        >
          {if match?(%{status: :running}, @power_state), do: "Checking…", else: "Refresh"}
        </button>
      </div>
      <div style="display: flex; gap: 0.5rem; flex-wrap: wrap;">
        <button
          class="btn btn-primary btn-sm"
          phx-click="power_action"
          phx-value-action="on"
          phx-target={@myself}
          disabled={@bmc_busy or match?(%{status: :running}, @power_state)}
        >Power On</button>
        <button
          class="btn btn-outline btn-sm"
          phx-click="power_action"
          phx-value-action="soft"
          phx-target={@myself}
          disabled={@bmc_busy or match?(%{status: :running}, @power_state)}
        >Graceful Restart</button>
        <button
          class="btn btn-outline btn-sm"
          phx-click="power_action"
          phx-value-action="reset"
          phx-target={@myself}
          disabled={@bmc_busy or match?(%{status: :running}, @power_state)}
          data-confirm="Force reset this host?"
        >Force Reset</button>
        <button
          class="btn btn-danger btn-sm"
          phx-click="power_action"
          phx-value-action="off"
          phx-target={@myself}
          disabled={@bmc_busy or match?(%{status: :running}, @power_state)}
          data-confirm="Force power off this host?"
        >Force Off</button>
        <button
          class="btn btn-outline btn-sm"
          phx-click="pxe_boot_once"
          phx-target={@myself}
          disabled={@bmc_busy}
          data-confirm="Set one-time PXE boot override?"
          style="margin-left: auto;"
        >PXE Boot (Once)</button>
        <button
          class="btn btn-warning btn-sm"
          phx-click="mc_reset_cold"
          phx-target={@myself}
          disabled={@bmc_busy}
          data-confirm="Cold-reset the BMC? This reboots the management controller itself (~60s downtime)."
          title="ipmitool mc reset cold"
        >MC Reset Cold</button>
      </div>
    </div>
    """
  end

  defp render_power_state(%{power_state: %{status: :running}} = assigns) do
    ~H"""
    <span style="color: var(--color-text-muted); font-style: italic;">checking…</span>
    """
  end

  defp render_power_state(%{power_state: %{status: :error, reason: reason}} = assigns) do
    assigns = assign(assigns, :err, reason)

    ~H"""
    <span style="color: #dc3545; font-family: monospace; font-size: 0.875rem;" title={@err}>
      ✗ {@err}
    </span>
    """
  end

  defp render_power_state(%{power_state: %{status: :ok, state: state}} = assigns) do
    color = power_state_color(state)
    assigns = assigns |> assign(:state, state) |> assign(:dot_color, color)

    ~H"""
    <span style="display: inline-flex; align-items: center; gap: 0.4rem;">
      <span style={"width: 10px; height: 10px; border-radius: 50%; background: #{@dot_color}; display: inline-block; flex-shrink: 0;"}></span>
      <strong style={"color: #{@dot_color}"}>{@state}</strong>
    </span>
    """
  end

  # ---------------------------------------------------------------------------
  # Render ... terminal panel (chassis / sensors / fru / sel)
  # ---------------------------------------------------------------------------

  defp render_terminal_panel(assigns, :idle, _tab) do
    ~H"""
    <div style="background: #0f172a; border-radius: 4px; padding: 1rem; font-family: monospace; font-size: 0.8125rem; color: #475569; font-style: italic;">
      not loaded
    </div>
    """
  end

  defp render_terminal_panel(assigns, %{cmd: cmd, status: :running}, _tab) do
    assigns = assign(assigns, :cmd_text, cmd)

    ~H"""
    <div>
      {render_cmd_bar(assigns)}
      <div style="background: #0f172a; border-radius: 0 0 4px 4px; padding: 0.75rem 1rem; font-family: monospace; font-size: 0.8125rem; min-height: 3.5rem; display: flex; align-items: center; gap: 0.5rem;">
        <span style="color: #f59e0b; animation: pulse 1s infinite;">▶</span>
        <span style="color: #64748b;">running…</span>
      </div>
    </div>
    """
  end

  defp render_terminal_panel(assigns, %{cmd: cmd, status: :ok, output: output}, tab) do
    assigns = assigns |> assign(:cmd_text, cmd) |> assign(:output, output) |> assign(:refresh_tab, tab)

    ~H"""
    <div>
      {render_cmd_bar(assigns)}
      <div style="background: #0f172a; border-radius: 0 0 4px 4px; padding: 0.75rem 1rem;">
        <pre style="color: #e2e8f0; margin: 0; font-family: monospace; font-size: 0.8125rem; white-space: pre-wrap; word-break: break-word; max-height: 480px; overflow-y: auto;">{@output}</pre>
      </div>
      <div style="margin-top: 0.5rem; display: flex; justify-content: flex-end;">
        <button class="btn btn-outline btn-sm" phx-click="refresh_tab" phx-value-tab={@refresh_tab} phx-target={@myself}>
          Refresh
        </button>
      </div>
    </div>
    """
  end

  defp render_terminal_panel(assigns, %{cmd: cmd, status: :error, output: output}, tab) do
    assigns = assigns |> assign(:cmd_text, cmd) |> assign(:output, output) |> assign(:refresh_tab, tab)

    ~H"""
    <div>
      {render_cmd_bar(assigns)}
      <div style="background: #0f172a; border-radius: 0 0 4px 4px; padding: 0.75rem 1rem;">
        <pre style="color: #f87171; margin: 0; font-family: monospace; font-size: 0.8125rem; white-space: pre-wrap; word-break: break-word;">{@output}</pre>
      </div>
      <div style="margin-top: 0.5rem; display: flex; justify-content: flex-end;">
        <button class="btn btn-outline btn-sm" phx-click="refresh_tab" phx-value-tab={@refresh_tab} phx-target={@myself}>
          Retry
        </button>
      </div>
    </div>
    """
  end

  # Shared dark command bar ... expects assigns.cmd_text
  defp render_cmd_bar(assigns) do
    ~H"""
    <div style="background: #0f172a; border-radius: 4px 4px 0 0; padding: 0.5rem 1rem; font-family: monospace; font-size: 0.8rem; display: flex; align-items: baseline; gap: 0.6rem; border-bottom: 1px solid #1e293b;">
      <span style="color: #334155; user-select: none; flex-shrink: 0;">$</span>
      <span style="color: #94a3b8; word-break: break-all; line-height: 1.5;">{@cmd_text}</span>
    </div>
    """
  end

  # ---------------------------------------------------------------------------
  # Render ... diagnostics tab
  # ---------------------------------------------------------------------------

  defp render_diag_panel(%{diag: :idle} = assigns) do
    ~H"""
    <div style="text-align: center; padding: 2rem 0;">
      <p style="color: var(--color-text-muted); margin-bottom: 1rem;">
        Run a connectivity check to diagnose ipmitool issues.
      </p>
      <button class="btn btn-primary btn-sm" phx-click="run_diagnostics" phx-target={@myself}>
        Run Diagnostics
      </button>
    </div>
    """
  end

  defp render_diag_panel(%{diag: :loading} = assigns) do
    ~H"""
    <span style="color: var(--color-text-muted); font-style: italic;">Running diagnostics…</span>
    """
  end

  defp render_diag_panel(%{diag: {:ok, d}} = assigns) do
    test_output =
      case d.test_result do
        {:ok, output} -> output
        {:error, reason} -> reason
      end

    assigns = assigns |> assign(:d, d) |> assign(:test_output, test_output)

    ~H"""
    <div style="font-family: monospace; font-size: 0.875rem;">
      <%!-- Structured checks --%>
      <div style="display: grid; grid-template-columns: auto 1fr; gap: 0.4rem 1.5rem; margin-bottom: 1.5rem; align-items: baseline;">
        <span style="color: var(--color-text-muted);">ipmitool</span>
        <span style={if @d.ipmitool_path, do: "color: #22c55e;", else: "color: #ef4444; font-weight: 600;"}>
          {if @d.ipmitool_path, do: "✓ #{@d.ipmitool_path}", else: "✗ not found in PATH ... install ipmitool on the server"}
        </span>

        <span style="color: var(--color-text-muted);">host</span>
        <span style={if @d.host_configured, do: "color: #22c55e;", else: "color: #ef4444; font-weight: 600;"}>
          {if @d.host_configured, do: "✓ #{@d.host}", else: "✗ not configured"}
        </span>

        <span style="color: var(--color-text-muted);">username</span>
        <span style={if @d.username_configured, do: "color: #22c55e;", else: "color: #f59e0b;"}>
          {if @d.username_configured, do: "✓ set", else: "⚠ not set (anonymous auth)"}
        </span>

        <span style="color: var(--color-text-muted);">password</span>
        <span style={if @d.password_configured, do: "color: #22c55e;", else: "color: #f59e0b;"}>
          {if @d.password_configured, do: "✓ set", else: "⚠ not set (anonymous auth)"}
        </span>
      </div>

      <%!-- Command + result in terminal style --%>
      <div style="background: #0f172a; border-radius: 4px 4px 0 0; padding: 0.5rem 1rem; border-bottom: 1px solid #1e293b; display: flex; gap: 0.6rem; align-items: baseline;">
        <span style="color: #334155; user-select: none;">$</span>
        <span style="color: #94a3b8; font-size: 0.8rem; word-break: break-all;">{@d.command_preview}</span>
      </div>
      <div style="background: #0f172a; border-radius: 0 0 4px 4px; padding: 0.75rem 1rem;">
        <pre style={"color: #{if match?({:ok, _}, @d.test_result), do: "#4ade80", else: "#f87171"}; margin: 0; font-size: 0.8rem; white-space: pre-wrap; word-break: break-word;"}>{@test_output}</pre>
      </div>

      <div style="margin-top: 1rem;">
        <button class="btn btn-outline btn-sm" phx-click="run_diagnostics" phx-target={@myself}>
          Re-run
        </button>
      </div>
    </div>
    """
  end
end
