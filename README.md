# metadata

bare metal provisioning service. PXE boot → ephemeral Alpine → cloud-init cloud image. supports ubuntu, debian, fedora, and other cloud-init distros.

single POST creates a config + instance. config is the cloud-init definition, instance is the representation of the deployed machine and its lifecycle status (`created` → `provisioned` → `deployed`).

## create config + instance

```
curl -s -X POST http://metadata.vm.example.com:4000/api/configs \
  -H "Content-Type: application/json" \
  -d '{
    "config": {
      "mac": "52:54:00:39:2b:a8",
      "hostname": "ubuntu",
      "timezone": "America/New_York",
      "locale": "en_US.UTF-8",
      "ssh_pwauth": true,
      "users": [
        {
          "name": "ubuntu",
          "plain_text_passwd": "ubuntu",
          "lock_passwd": false,
          "shell": "/bin/bash",
          "groups": ["sudo"],
          "sudo": "ALL=(ALL) NOPASSWD:ALL"
        }
      ]
    },
    "instance": {
      "distro": "ubuntu",
      "image_url": "https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img"
    }
  }'
```

instance is optional, you can create a config without one and attach an instance later.

## get config

```
curl -s http://metadata.vm.example.com:4000/api/configs/52:54:00:39:2b:a8
curl -s http://metadata.vm.example.com:4000/api/configs/525400392ba8
```

colons, dashes, dots, or no separators all work.

## list all configs

```
curl -s http://metadata.vm.example.com:4000/api/configs
```

## update config

```
curl -s -X PUT http://metadata.vm.example.com:4000/api/configs/525400392ba8 \
  -H "Content-Type: application/json" \
  -d '{
    "config": {
      "timezone": "Europe/London",
      "packages": ["curl", "vim", "htop"]
    }
  }'
```

## delete config

cascades through all associated tables (users, groups, ssh, ntp, apt, instance, etc).

```
curl -s -X DELETE http://metadata.vm.example.com:4000/api/configs/525400392ba8
```

## instance endpoints

instances can also be managed directly without touching the config.

```
curl -s http://metadata.vm.example.com:4000/api/instances
curl -s http://metadata.vm.example.com:4000/api/instances/525400392ba8
curl -s -X PUT http://metadata.vm.example.com:4000/api/instances/525400392ba8 \
  -H "Content-Type: application/json" \
  -d '{"instance": {"distro": "debian", "image_url": "https://cloud.debian.org/images/cloud/bookworm/latest/debian-12-generic-amd64.qcow2"}}'
curl -s -X DELETE http://metadata.vm.example.com:4000/api/instances/525400392ba8
```

## cloud-init endpoints

served to the target machine during provisioning. these are the NoCloud datasource paths that cloud-init expects.

```
curl -s http://metadata.vm.example.com:4000/boot/userdata?mac=525400392ba8
curl -s http://metadata.vm.example.com:4000/configs/525400392ba8/meta-data
curl -s http://metadata.vm.example.com:4000/configs/525400392ba8/vendor-data
curl -s http://metadata.vm.example.com:4000/configs/525400392ba8/network-config
```

## boot endpoints

consumed by the ephemeral Alpine and target OS during provisioning.

```
curl -s http://metadata.vm.example.com:4000/boot/ipxe?mac=525400392ba8
curl -s http://metadata.vm.example.com:4000/boot/config?mac=525400392ba8
curl -s http://metadata.vm.example.com:4000/boot/metadata.apkovl.tar.gz
curl -s http://metadata.vm.example.com:4000/boot/modloop
curl -s -X POST http://metadata.vm.example.com:4000/boot/provisioned?mac=525400392ba8
curl -s -X POST http://metadata.vm.example.com:4000/boot/deployed?mac=525400392ba8
curl -s -X POST http://metadata.vm.example.com:4000/boot/reset?mac=525400392ba8
curl -s -X POST http://metadata.vm.example.com:4000/boot/progress?mac=525400392ba8 \
  -H "Content-Type: application/json" -d '{"stage": "image_written"}'
```

`/boot/ipxe` returns the iPXE script that chainloads the provisioning environment. `/boot/config` returns the instance's distro, image_url, and hostname as JSON. `/boot/metadata.apkovl.tar.gz` serves the Alpine overlay archive. `/boot/modloop` serves the kernel modules file (kept out of TFTP server memory).

instance status transitions: `created` → `provisioned` → `deployed`. the ephemeral Alpine calls `/boot/provisioned` after writing the disk image. cloud-init on the target OS calls `/boot/deployed` as a late_cmd after first boot completes. the deployed callback is automatically appended to cloud-init runcmd for every instance.

## re-provisioning

```
curl -s -X POST http://metadata.vm.example.com:4000/boot/reset?mac=525400392ba8
```

resets an instance back to `created` so it can PXE boot and provision again from scratch. the reset flushes all DHCP, TFTP, and HTTP history for that MAC so the stream replay only shows the current provisioning cycle, not stale events from the previous deploy. also kills any active provision tracker for the MAC ... the next DHCP DISCOVER spawns a fresh one starting from `:idle`. also clears `provision_stage` back to nil.

## provisioning script progress

the provisioning script running on the ephemeral Alpine reports its own progress by curling back at each milestone. this is a separate lane from the tracker's observation chain ... the service can't pause or introspect the bash process, but it records how far the script got so you can see "it downloaded the image but never wrote it" without needing serial console access.

```
curl -s -X POST "http://metadata.vm.example.com:4000/boot/progress?mac=525400392ba8" \
  -H "Content-Type: application/json" -d '{"stage": "modloop_loaded"}'
```

the `provision_stage` column on the instance is the script's notebook ... it writes whatever stage it's at, no validation, no forward-only constraint. the script is the state machine for this column. on re-provision (`POST /boot/reset`), it resets to nil.

the expected stages are:

```
modloop_loaded      kernel modules loaded from HTTP
drivers_loaded      hardware drivers initialized
config_fetched      GET /boot/config returned distro + image URL
disk_identified     target disk found and selected
image_downloaded    cloud image downloaded (and converted if needed)
image_written       image written to target disk
cloud_init_overlay  cloud-init NoCloud datasource written to disk
script_complete     provisioning script finished, about to reboot
```

but the endpoint accepts any string ... the script owns this column and can write whatever it wants, including custom stages or error descriptions.

each progress callback broadcasts a `{:provision_event, %{subsystem: :script, event: stage}}` on PubSub so the SSE stream shows script progress in real time alongside the tracker's observation events. the two lanes don't intersect ... the tracker ignores script progress, and `provision_stage` is independent of the tracker's stage machine.

`provision_stage` is visible in `GET /api/instances/:mac` and resets to nil on `POST /boot/reset`.

## live provisioning stream

SSE endpoint that streams the entire provisioning lifecycle for a MAC in real time. on connect it replays all history from DHCP, TFTP, and HTTP buffers chronologically, then subscribes to PubSub and streams live events as they happen. stage transitions are injected as bookmark events.

```
curl -N "http://metadata.vm.example.com:4000/boot/stream?mac=525400392ba8"
```

quote the URL ... zsh treats `?` as a glob character.

output (newline-delimited JSON, SSE format):

```
data: {"stage":"connected","event":"stream opened","mac":"52:54:00:39:2B:A8",...}
data: {"stage":"waiting_for_pxe","event":"stage_transition",...}
data: {"subsystem":"dhcp","event":"discover_received","detail":"arch=efi_x64 file=ipxe.efi","replay":true,...}
data: {"subsystem":"dhcp","event":"offer_sent",...}
data: {"subsystem":"dhcp","event":"request_received",...}
data: {"stage":"pxe_handshake_complete","event":"stage_transition",...}
data: {"subsystem":"dhcp","event":"ack_sent",...}
data: {"stage":"tftp_boot","event":"stage_transition",...}
data: {"subsystem":"tftp","event":"ipxe.efi","detail":"complete 847.2KB @ 706.0KB/s",...}
data: {"stage":"ipxe_chain","event":"stage_transition",...}
data: {"subsystem":"http","event":"GET /boot/ipxe","detail":"200 1234µs 512B",...}
data: {"subsystem":"http","event":"GET /boot/config",...}
data: {"stage":"cloud_init","event":"stage_transition",...}
data: {"subsystem":"http","event":"GET /boot/userdata",...}
data: {"subsystem":"http","event":"GET /configs/525400392ba8/meta-data",...}
data: {"stage":"provisioned","event":"stage_transition",...}
data: {"subsystem":"http","event":"POST /boot/provisioned",...}
data: {"stage":"live","event":"history replay complete, streaming live events",...}
data: {"stage":"deployed","event":"stream complete ... instance deployed",...}
```

stages: `waiting_for_pxe` → `pxe_handshake_complete` → `tftp_boot` → `ipxe_chain` → `cloud_init` → `provisioned` → `deployed`

the stream closes automatically when the target OS calls `POST /boot/deployed`, which broadcasts `{:provision_complete, mac}` on PubSub. if the instance is already in `deployed` status on connect, it replays history and closes immediately. if PubSub crashes, the stream sends an error event and closes (subscriptions are unrecoverable).

sends a keepalive every 30s to keep proxies from dropping the connection. the keepalive counter resets whenever a real event arrives. after 60 consecutive keepalives with no real events (~30 minutes idle), the stream sends a `:timeout` event and closes ... this prevents zombie streams from living forever if a client silently disappears behind a buffering proxy. if a chunk write fails at any point (client disconnected), the stream exits immediately instead of continuing to send into the void.

all exit paths (deployed, already-deployed, PubSub crash, keepalive timeout, chunk failure, exception) explicitly unsubscribe from PubSub topics before returning. the tracker's `terminate/2` callback also explicitly unsubscribes as belt-and-suspenders alongside the BEAM's automatic subscription cleanup on process death.

## supervision tree

```
Metadata.Application (:one_for_one)
├─ Metadata.Repo
├─ Phoenix.PubSub (Metadata.PubSub)
├─ Metadata.Provision.Supervisor (:rest_for_one)
│  ├─ Registry (Metadata.Provision.Registry)
│  └─ DynamicSupervisor (Metadata.Provision.TrackerSupervisor)
│     └─ Tracker<mac> (:transient) ... one per active provision
├─ Metadata.History (Metadata.HTTP.History)
├─ Bandit (HTTP on port 4000)
├─ Metadata.DHCP.Supervisor (:one_for_all)
│  ├─ Registry (Metadata.DHCP.Registry)
│  ├─ Metadata.History (Metadata.DHCP.History)
│  ├─ DynamicSupervisor (Metadata.DHCP.SessionSupervisor)
│  │  └─ Session<mac> (:transient) ... one per PXE handshake
│  └─ Metadata.DHCP.Server (UDP :67)
└─ Metadata.TFTP.Supervisor (:rest_for_one)
   ├─ Metadata.History (Metadata.TFTP.History)
   ├─ Metadata.TFTP.Server (UDP :69)
   └─ DynamicSupervisor (Metadata.TFTP.SessionSupervisor)
      └─ Session<ip:port> (:transient) ... one per file transfer
```

DHCP uses `:one_for_all` because the Registry, History, SessionSupervisor, and Server form a tight coupling ... any single failure invalidates the others. TFTP uses `:rest_for_one` so that a Server crash also tears down the SessionSupervisor (orphaned sessions hold dead ephemeral sockets). Provision uses `:rest_for_one` so a Registry crash also restarts the DynamicSupervisor (lost registrations invalidate `:via` lookups). all session processes are `:transient` ... they don't respawn on normal exit (completed protocol exchange) or on crash (client-side state is gone anyway).

## iex introspection

connect with `iex -S mix` or remote shell into a running node. every command below works at the prompt.

### system overview

```elixir
Metadata.Status.all()            # full snapshot: every subsystem, sessions, history
Metadata.Status.tree()           # prints supervision tree with PIDs
Metadata.Status.repo()           # postgres connectivity check
```

### dhcp

```elixir
Metadata.Status.dhcp()           # listener counters: packets_received, pxe_dispatched, non_pxe_ignored, decode_errors, active_sessions
Metadata.DHCP.Server.status()    # same thing, direct call
```

### dhcp sessions (live, in-flight pxe handshakes)

```elixir
Metadata.Status.dhcp_sessions()                  # all active handshakes
Metadata.DHCP.Session.list_active()              # same, direct call
Metadata.DHCP.Session.status("52:54:00:39:2B:A8") # single session by MAC
Metadata.DHCP.Session.lookup("52:54:00:39:2B:A8") # get PID for a MAC
Metadata.DHCP.Session.status(pid)                  # single session by PID
```

### tftp

```elixir
Metadata.Status.tftp()           # listener counters: requests, not_found, sessions_started, session_errors, files_loaded, active_sessions
Metadata.TFTP.Server.status()    # same thing, direct call
Metadata.TFTP.Server.files()     # list of filenames loaded into memory
```

### tftp sessions (live, in-flight file transfers)

```elixir
Metadata.Status.tftp_sessions()       # all active transfers with progress
Metadata.TFTP.Session.list_active()   # same, direct call
Metadata.TFTP.Session.status(pid)     # single transfer: progress_pct, bytes_sent, transfer_rate, retransmits, block-level state
```

### history (completed sessions survive process death)

```elixir
# dhcp history ... completed PXE handshakes
Metadata.Status.dhcp_history()        # last 10
Metadata.Status.dhcp_history(50)      # last 50
Metadata.History.all(Metadata.DHCP.History)   # all entries in buffer (up to 100)
Metadata.History.count(Metadata.DHCP.History) # how many entries stored

# tftp history ... completed file transfers
Metadata.Status.tftp_history()        # last 10
Metadata.Status.tftp_history(50)      # last 50
Metadata.History.all(Metadata.TFTP.History)
Metadata.History.count(Metadata.TFTP.History)

# http history ... every request through the plug pipeline
Metadata.Status.http_history()        # last 10
Metadata.Status.http_history(50)      # last 50
Metadata.History.all(Metadata.HTTP.History)
Metadata.History.count(Metadata.HTTP.History)
```

### searching history

```elixir
# find all DHCP records for a specific MAC
Metadata.History.find(Metadata.DHCP.History, fn e -> e.client_mac == "52:54:00:39:2B:A8" end)

# find timed-out TFTP transfers
Metadata.History.find(Metadata.TFTP.History, fn e -> e.final_state == :timed_out end)

# find failed HTTP requests
Metadata.History.find(Metadata.HTTP.History, fn e -> e.status >= 400 end)

# find all boot-related HTTP requests
Metadata.History.find(Metadata.HTTP.History, fn e -> e.path =~ "/boot/" end)

# clear a history buffer
Metadata.History.clear(Metadata.DHCP.History)

# clear entries matching a predicate (e.g. one MAC only)
Metadata.History.clear_for(Metadata.DHCP.History, fn e -> e.client_mac == "52:54:00:39:2B:A8" end)
```

### full provisioning trace by mac

correlates DHCP, TFTP, and HTTP records into one chronological timeline.

```elixir
Metadata.Provision.trace("52:54:00:39:2B:A8")   # full timeline for one machine
Metadata.Provision.trace("525400392ba8")          # bare MAC works too
Metadata.Provision.list_macs()                    # all MACs seen across all subsystems
Metadata.Provision.clear_history("52:54:00:39:2B:A8")  # flush all history for a MAC (done automatically on reset)
Metadata.Status.trace("52:54:00:39:2B:A8")       # same as Provision.trace, convenience alias

# reset instance for re-provisioning (resets status, flushes history, kills tracker)
Metadata.Instances.reset_instance("525400392ba8")

# check how far the provisioning script got
Metadata.Instances.get_instance("525400392ba8").provision_stage
# => "image_written"

# valid provision stages (ordered)
Metadata.Models.Instance.provision_stages()
```

### provision tracker (per-MAC state machine)

a Tracker GenServer is spawned per MAC on first DHCP DISCOVER. it subscribes to PubSub, classifies every event into a stage, and maintains a forward-only state machine you can freeze, inspect, poke, and resume from IEx.

each stage has a defined **baton pass** ... one specific event that advances to the next stage. everything else at that stage is a retry. the tracker counts retries, tracks how long it's been holding at each stage, and tells you exactly what it's waiting for.

```
stage               waiting for (baton pass)
──────────────────  ──────────────────────────────────────────
idle                DHCP DISCOVER from PXE client
pxe_discover        DHCP OFFER sent to client
pxe_offer           DHCP ACK sent to client
pxe_ack             TFTP RRQ for boot file
tftp_boot           GET /boot/ipxe (iPXE chain request)
ipxe_chain          GET /boot/userdata (cloud-init fetch)
cloud_init          POST /boot/provisioned (disk written)
provisioned         second DHCP DISCOVER (target OS reboot)
rebooting           GET /meta-data (cloud-init on target)
cloud_init_target   POST /boot/deployed (cloud-init done)
deployed            terminal ... provision complete
```

if a step is failing, the external system retries (PXE client resends DISCOVER, cloud-init retries runcmd, etc). the tracker sees each retry, increments the attempt counter, and holds position. the stage never advances until the baton pass event arrives. this is the holding pattern.

```elixir
# find and inspect a tracker ... see what it's waiting for and how long it's been stuck
pid = Metadata.Provision.Tracker.lookup("52:54:00:0f:1d:62")
Metadata.Provision.Tracker.status("52:54:00:0f:1d:62")
# => %{stage: :cloud_init_target, waiting_for: "POST /boot/deployed (cloud-init done)",
#       stuck_for_ms: 47230, attempts: 12, ...}

Metadata.Provision.Tracker.list_active()
Metadata.Provision.Tracker.stages()         # ordered stage list
Metadata.Provision.Tracker.baton_passes()   # all baton pass definitions
Metadata.Provision.Tracker.baton_for(:cloud_init)  # single stage definition

# freeze mid-provision ... events queue in mailbox, nothing processes
:sys.suspend(pid)

# inspect queued messages while frozen
Process.info(pid, :messages)

# inspect internal state (full struct: stage, events, transitions, timing)
:sys.get_state(pid)

# fix code, recompile module, then resume ... next retry uses new code
:sys.resume(pid)

# trace every message in real time
:sys.trace(pid, true)
:sys.trace(pid, false)

# manually force a stage (skips forward-only validation, resets attempts)
Metadata.Provision.Tracker.force_stage(pid, :provisioned)

# inject a synthetic event for testing
Metadata.Provision.Tracker.inject_event(pid, %{
  subsystem: :http,
  event: "POST /boot/deployed?mac=5254000f1d62",
  timestamp: DateTime.utc_now()
})

# start a tracker manually (normally auto-started on DHCP DISCOVER)
Metadata.Provision.Tracker.ensure_started("52:54:00:0f:1d:62")
```

the fix-and-retry workflow: notice a stage is stuck (high attempt count, growing stuck_for_ms). suspend the tracker if you want to pause observation. edit the failing code (cloud-init template, DHCP packet builder, whatever). `recompile()` in IEx. resume the tracker. the external system's next retry hits your fixed code. if the fix works, the baton pass event arrives and the tracker advances. if not, it stays put and you try again. each transition records `held_for_ms` and `attempts_at_stage` so you can see exactly how long each step took and how many retries it needed.

to freeze the actual protocol handler mid-exchange (not just the observer), suspend the session process directly:

```elixir
# freeze a DHCP handshake between OFFER and ACK
pid = Metadata.DHCP.Session.lookup("52:54:00:0f:1d:62")
:sys.suspend(pid)   # ACK never sends, client waits
# edit send_ack/2, recompile, then:
:sys.resume(pid)     # ACK sends with new code

# freeze a TFTP transfer mid-block
[s] = Metadata.TFTP.Session.list_active()
:sys.suspend(s.pid)  # blocks queue in UDP buffer
:sys.resume(s.pid)   # transfer continues
```

the tracker uses `restart: :transient` ... it stops normally on `:deployed` and doesn't respawn. if it crashes mid-provision, investigate from IEx and restart manually with `ensure_started/1`. the database `status` column is the durable record; the tracker recovers its stage from the DB on startup.

### raw genserver state

```elixir
:sys.get_state(Metadata.DHCP.Server)   # raw struct: socket, tftp_host, counters
:sys.get_state(Metadata.TFTP.Server)   # raw struct: socket, files map, counters
:sys.get_state(Metadata.DHCP.History)  # ring buffer internals: queue, count, max
:sys.get_state(Metadata.TFTP.History)
:sys.get_state(Metadata.HTTP.History)

# provision tracker raw state (use lookup to get PID first)
pid = Metadata.Provision.Tracker.lookup("52:54:00:0f:1d:62")
:sys.get_state(pid)   # full struct: stage, events list, transitions log, timing, attempts
```

### live otp tracing

```elixir
# trace every message hitting the DHCP listener
:sys.trace(Metadata.DHCP.Server, true)
:sys.trace(Metadata.DHCP.Server, false)  # turn off

# trace a specific in-flight TFTP transfer
[s] = Metadata.TFTP.Session.list_active()
:sys.trace(s.pid, true)    # prints every message to console
:sys.trace(s.pid, false)

# trace a live DHCP handshake
pid = Metadata.DHCP.Session.lookup("52:54:00:39:2B:A8")
:sys.trace(pid, true)

# trace a provision tracker
pid = Metadata.Provision.Tracker.lookup("52:54:00:0f:1d:62")
:sys.trace(pid, true)      # see every PubSub event as it arrives
```

### process info

```elixir
# message queue length (detect backpressure)
Process.info(Process.whereis(Metadata.DHCP.Server), :message_queue_len)
Process.info(Process.whereis(Metadata.TFTP.Server), :message_queue_len)

# memory usage
Process.info(Process.whereis(Metadata.DHCP.Server), :memory)

# all registered processes in the DHCP registry
Registry.select(Metadata.DHCP.Registry, [{{:"$1", :"$2", :_}, [], [{{:"$1", :"$2"}}]}])

# all registered provision trackers
Registry.select(Metadata.Provision.Registry, [{{:"$1", :"$2", :_}, [], [{{:"$1", :"$2"}}]}])

# count children under a DynamicSupervisor
DynamicSupervisor.count_children(Metadata.DHCP.SessionSupervisor)
DynamicSupervisor.count_children(Metadata.TFTP.SessionSupervisor)
DynamicSupervisor.count_children(Metadata.Provision.TrackerSupervisor)

# list all children of any supervisor
Supervisor.which_children(Metadata.DHCP.Supervisor)
Supervisor.which_children(Metadata.TFTP.Supervisor)
Supervisor.which_children(Metadata.Provision.Supervisor)
Supervisor.which_children(Metadata.Supervisor)
```
