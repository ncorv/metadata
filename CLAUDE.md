# Claude Instructions for this Project

## Environment Setup (run once per session before any mix command)

```bash
# Run from the project root directory
bash .claude/setup_elixir_env.sh
export PATH="$HOME/otp24/usr/lib/erlang/bin:$HOME/elixir/bin:$HOME/cmake/usr/bin:$HOME/postgres/usr/lib/postgresql/14/bin:$PATH"
export LD_LIBRARY_PATH="$HOME/cmake/usr/lib/aarch64-linux-gnu:$HOME/postgres/usr/lib/aarch64-linux-gnu:$LD_LIBRARY_PATH"
```

The script is idempotent — safe to re-run every session. It installs and starts:
- **OTP 24.2.1** from Ubuntu Jammy `.deb` packages → `$HOME/otp24`
- **Elixir 1.16.3** from GitHub precompiled zip → `$HOME/elixir`
- **cmake 3.22** from Jammy `.deb` packages → `$HOME/cmake` (required to build the `lazy_html` NIF)
- **PostgreSQL 14** from Jammy `.deb` packages → `$HOME/postgres`, data in `$HOME/pgdata`

PostgreSQL runs on localhost:5432 as user `postgres` / password `postgres`. Use `MIX_BUILD_PATH=$HOME/mix_build` to keep build artifacts in the session's home directory.

If the setup script fails to download Elixir (network restriction), unzip the pre-downloaded zip from `/tmp/elixir-otp-24.zip` into `$HOME/elixir` manually:
```bash
mkdir -p $HOME/elixir && unzip -q /tmp/elixir-otp-24.zip -d $HOME/elixir
```

### First-time DB setup (only needed if pgdata is new)

```bash
MIX_BUILD_PATH=$HOME/mix_build MIX_ENV=test mix ecto.create
MIX_BUILD_PATH=$HOME/mix_build MIX_ENV=test mix ecto.migrate
```

### Starting PostgreSQL if it stopped

```bash
pg_ctl start -D $HOME/pgdata -l $HOME/pgdata/pg.log -o "-h 127.0.0.1 -p 5432 -k $HOME/pgdata"
```

---

## Required Checks After Every Change

All three must pass before marking any task done. Fix failures before moving on.

```bash
export PATH="$HOME/otp24/usr/lib/erlang/bin:$HOME/elixir/bin:$HOME/cmake/usr/bin:$HOME/postgres/usr/lib/postgresql/14/bin:$PATH"
export LD_LIBRARY_PATH="$HOME/cmake/usr/lib/aarch64-linux-gnu:$HOME/postgres/usr/lib/aarch64-linux-gnu:$LD_LIBRARY_PATH"

# 1. Elixir compile — zero warnings allowed
MIX_BUILD_PATH=$HOME/mix_build MIX_ENV=dev mix compile --warnings-as-errors

# 2. Full Elixir test suite — 0 failures (count grows as features are added)
MIX_BUILD_PATH=$HOME/mix_build MIX_ENV=test mix test

# 3. JavaScript unit tests
cd assets && npm test
```

---

## Project Overview

Phoenix LiveView app (`Metadata`) that manages cloud-init configurations for bare metal provisioning. Key areas:

- `lib/metadata_web/live/config_live/` — LiveView for Config edit, including YAML editor
- `lib/metadata/cloud_init_serializer.ex` — renders canonical cloud-config template with `[...]` placeholders
- `lib/metadata/yaml_config_parser.ex` — parses cloud-config YAML string back into Config changeset params
- `assets/js/hooks/yaml_editor.js` — CodeMirror 6 hook with expand/minimize; expand is server-driven via `pushEvent('expand_yaml')` / `handleEvent('expanded_yaml')`
- `assets/js/hooks/yaml_utils.js` — `stripToMinimal/1`, `stripPlaceholders/1` utilities (no client-side template building)
- `assets/test/yaml_utils.test.js` — Vitest unit tests for yaml_utils (15 tests)
- `lib/metadata_web/live/dashboard_live/provisioning.ex` — provisioning dashboard with gate hold/resume controls
- `lib/metadata/provision/tracker.ex` — GenServer per MAC tracking provisioning state and gate control
- `lib/metadata_web/live/hypervisor_live/` — KVM/libvirt hypervisor management over SSH
- `lib/metadata_web/live/bare_metal_live/` — bare metal host management with Redfish/IPMI BMC control
- `lib/metadata/bmc/redfish.ex` — Redfish operator (power state, power actions, PXE boot override)
- `lib/metadata/bmc/ipmi.ex` — IPMI operator via `ipmitool` (fallback when no Redfish endpoint)
- `priv/overlay/etc/local.d/provision.start` — shell script that runs on the bare metal Alpine ephemeral image

---

## Elixir Coding Standards

The gold standard for this codebase is the TFTP, DHCP, provisioning, and PXE boot code. All new and modified modules must match that level. The following rules are non-negotiable.

### Every module must have `@moduledoc`

Every `.ex` file gets a `@moduledoc`. Single-line for simple modules, multi-paragraph for complex ones.

```elixir
# Simple
@moduledoc "LiveView for listing and managing hypervisor hosts."

# Complex (BMC operators, GenServers, context modules)
@moduledoc """
Redfish BMC operator.

Sends power-management and boot-override commands to a physical host's
baseboard management controller via the Redfish RESTful API.

`endpoint` must be the full Redfish system URL, e.g.:

    https://192.168.1.100/redfish/v1/Systems/1
"""
```

### `@spec` on every public function

Every `def` (not `defp`) gets a `@spec`. LiveView/LiveComponent callbacks (which use `@impl true`) are exempt since the behaviour contract covers them.

```elixir
@spec get_power_state(bare_metal()) :: {:ok, String.t()} | {:error, String.t()}
def get_power_state(bare_metal) do ...
```

### `@type t()` on every schema and struct

Ecto schemas and any struct used as a type must define `@type t()` with all fields explicitly typed, including timestamps.

```elixir
@type t() :: %__MODULE__{
        mac: String.t() | nil,
        hostname: String.t() | nil,
        inserted_at: DateTime.t() | nil,
        updated_at: DateTime.t() | nil
      }
```

Named types for map shapes used across function specs:

```elixir
@type bare_metal :: %{
        redfish_endpoint: String.t() | nil,
        bmc_username: String.t() | nil,
        bmc_password: binary() | nil
      }
```

### Pattern matching in function heads — not `if`/`case` in the body

Split on structure and guards at the function head level. Never use `if bare_metal do ... else ... end` when you can match on the shape.

```elixir
# Wrong — if/else on nil check
def apply_action(socket, :edit, %{"mac" => mac}) do
  hypervisor = Hypervisors.get_hypervisor(mac)
  if hypervisor do
    assign(socket, :hypervisor, hypervisor)
  else
    push_navigate(socket, to: ~p"/dashboard/hypervisors")
  end
end

# Right — case with struct match
def apply_action(socket, :edit, %{"mac" => mac}) do
  case Hypervisors.get_hypervisor(mac) do
    %Hypervisor{} = hypervisor ->
      socket |> assign(:page_title, "Edit") |> assign(:hypervisor, hypervisor)
    nil ->
      socket |> put_flash(:error, "Not found") |> push_navigate(to: ~p"/dashboard/hypervisors")
  end
end
```

Split function heads on action atoms, not `case` inside the body:

```elixir
# Wrong
def update(%{action: action} = assigns, socket) do
  changeset = case action do
    :new -> Model.create_changeset(struct, %{})
    :edit -> Model.update_changeset(struct, %{})
  end
  ...
end

# Right
def update(%{resource: r, action: :new} = assigns, socket) do
  changeset = Model.create_changeset(r, %{})
  ...
end

def update(%{resource: r, action: :edit} = assigns, socket) do
  changeset = Model.update_changeset(r, %{})
  ...
end
```

### Guards (`when`) for type and value dispatch

Use guards on function heads when dispatching on type or sentinel values. The canonical guard for optional string fields:

```elixir
def get_power_state(%{redfish_endpoint: ep}) when ep in [nil, ""],
  do: {:error, "No Redfish endpoint configured"}

def get_power_state(bare_metal), do: ...
```

Guards on protocol/behaviour clauses:

```elixir
defp execute_bmc_action(%{redfish_endpoint: ep} = bare_metal, {:power, action})
     when is_binary(ep) and ep != "" do
  Redfish.power_action(bare_metal, map_redfish_action(action))
end

defp execute_bmc_action(bare_metal, {:power, action}) do
  IPMI.power_action(bare_metal, map_ipmi_action(action))
end
```

### `with` for railway-oriented programming

Any function that chains two or more fallible operations uses `with`. The happy path stays flat; errors fall into `else`.

```elixir
# Wrong — nested case
defp save(socket, :new, params) do
  case Context.create(params) do
    {:ok, record} ->
      notify_parent({:saved, record})
      {:noreply, push_patch(socket, to: socket.assigns.patch)}
    {:error, changeset} ->
      {:noreply, assign_form(socket, changeset)}
  end
end

# Right — with
defp save(socket, :new, params) do
  with {:ok, record} <- Context.create(params) do
    notify_parent({:saved, record})
    {:noreply, push_patch(socket, to: socket.assigns.patch)}
  else
    {:error, %Ecto.Changeset{} = changeset ->
      {:noreply, assign_form(socket, changeset)}
  end
end
```

### `@impl true` on callbacks — first clause only per arity group

Every callback (`mount`, `handle_params`, `handle_event`, `handle_info`, `handle_call`, `handle_cast`, `init`, `terminate`, `render`, `update`) gets `@impl true` on its **first** clause only. Subsequent clauses of the same function/arity are bare `def`/`defp`.

```elixir
@impl true
def handle_event("delete", %{"mac" => mac}, socket), do: ...

def handle_event("refresh", _, socket), do: ...   # no @impl on subsequent clauses

@impl true
def handle_info({FormComponent, {:saved, _, msg}}, socket), do: ...

def handle_info({:power_state_result, result}, socket), do: ...
def handle_info(_, socket), do: {:noreply, socket}
```

### `defp` for all helpers — no public helper functions

If a function is not a behaviour callback or part of a public API consumed by another module, it is `defp`. Private helpers go after all public callbacks.

### Section dividers

Use this exact divider style to group related clauses. Sections: Mount/Params, Events, Info, Private helpers, Render.

```elixir
# ---------------------------------------------------------------------------
# Events
# ---------------------------------------------------------------------------

@impl true
def handle_event("delete", ...) ...

# ---------------------------------------------------------------------------
# Info
# ---------------------------------------------------------------------------

@impl true
def handle_info(...) ...

# ---------------------------------------------------------------------------
# Private helpers
# ---------------------------------------------------------------------------

defp list_resources, do: ...

# ---------------------------------------------------------------------------
# Render
# ---------------------------------------------------------------------------

@impl true
def render(assigns) do
```

### Compile-time data as module attributes

Static lookup tables belong as `@module_attribute` maps, not as multi-clause functions. The compiler inlines them; the data lives in one place.

```elixir
# Wrong — multi-clause pattern for static data
defp vm_state_color("running"), do: "#22c55e"
defp vm_state_color("stopped"), do: "#9ca3af"
defp vm_state_color(_), do: "#9ca3af"

# Right — module attribute + single Map.get
@vm_state_colors %{
  "running" => "#22c55e",
  "stopped" => "#9ca3af",
  "paused" => "#f59e0b"
}

defp vm_state_color(state), do: Map.get(@vm_state_colors, state, "#9ca3af")
```

### DRY HTTP/external helpers — no copy-paste between methods

If `get`, `post`, and `patch` share 90% of their body, extract a single `request/N` dispatcher.

### Changeset @spec and @doc on schema modules

All public changeset functions in schema modules get both `@doc` and `@spec`:

```elixir
@doc "Changeset for creating — requires ssh_private_key."
@spec create_changeset(t(), map()) :: Ecto.Changeset.t()
def create_changeset(%__MODULE__{} = hypervisor, attrs) do
```

### `alias` the module you use most

If a module appears more than twice in a file, alias it. Use the aliased name in `@spec`, function calls, and pattern matches — not the fully qualified name.

```elixir
alias Metadata.Models.Hypervisor

@spec changeset_for_action(Hypervisor.t(), atom(), map()) :: Ecto.Changeset.t()
defp changeset_for_action(hv, :new, params), do: Hypervisor.create_changeset(hv, params)
```

---

## LiveView-Specific Conventions

- `handle_event` clauses of the same arity must be grouped together; only the **first** clause gets `@impl true`
- `handle_info` same rule — group all clauses, first gets `@impl true`, add a catch-all `def handle_info(_, socket), do: {:noreply, socket}`
- Private helpers (`defp`) go after all public callbacks, before `render/1`
- `render/1` is always last in the file
- Expand/template rendering is always server-rendered — never reconstruct YAML or complex state on the client (lossy round-trip)
- Async work (SSH calls, BMC polls) uses `Task.start/1` → `send(parent, result)` → `handle_info` — never block a LiveView process directly

---

## Project-Specific Domain Rules

- **MAC addresses** are always normalised to 12 lower-case hex digits, separators stripped, before storage and lookup. Call `Model.do_normalize_mac/1` before any `Repo` call that uses MAC as a key.
- **BMC protocol preference**: Redfish is always tried first when `redfish_endpoint` is a non-empty string. IPMI via `ipmitool` is the fallback. Guard-based function heads encode this — no `if has_redfish?` helper.
- **Gate stages** (`ipxe`, `pre_download`, `pre_write`, `pre_reboot`) are pre-armed from the dashboard dropdown; `provision.start` calls `/boot/gate?mac=...&stage=...` before each step and polls until it gets `{"action":"proceed"}`.
- **Blank lines in cloud-config templates** come from `""` entries in the `sections` list in `CloudInitSerializer.to_full_template/1` — do not add `\n` concatenation.
- **Encrypted fields** (`ssh_private_key`, `bmc_password`) use `Metadata.EctoTypes.EncryptedBinary`. On edit, if the user leaves the field blank, drop the key from params entirely to preserve the existing ciphertext — do not pass an empty string.
- ** WHEN Working on KVM proxy forwarding support, consult the kvm_test and docs directories in .claude for tests, how tos, and notes.