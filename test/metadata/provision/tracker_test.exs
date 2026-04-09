defmodule Metadata.Provision.TrackerTest do
  use ExUnit.Case, async: false

  alias Metadata.Provision.Tracker

  @mac "aa:bb:cc:dd:ee:10"
  @normalized "aabbccddee10"

  setup do
    # ensure no stale tracker from a previous test
    case Tracker.lookup(@mac) do
      pid when is_pid(pid) ->
        DynamicSupervisor.terminate_child(Metadata.Provision.TrackerSupervisor, pid)
        # wait for registry to deregister
        Process.sleep(10)

      nil ->
        :ok
    end

    :ok
  end

  describe "lifecycle" do
    test "ensure_started creates a tracker and is idempotent" do
      assert {:ok, pid} = Tracker.ensure_started(@mac)
      assert is_pid(pid)

      # second call returns same pid
      assert {:ok, ^pid} = Tracker.ensure_started(@mac)
    end

    test "lookup finds tracker by any MAC format" do
      {:ok, pid} = Tracker.ensure_started(@mac)

      assert Tracker.lookup(@mac) == pid
      assert Tracker.lookup("AA:BB:CC:DD:EE:10") == pid
      assert Tracker.lookup("AABBCCDDEE10") == pid
      assert Tracker.lookup(@normalized) == pid
    end

    test "tracker starts in :idle stage with zero attempts" do
      {:ok, _pid} = Tracker.ensure_started(@mac)
      status = Tracker.status(@mac)

      assert status.stage == :idle
      assert status.attempts == 0
      assert status.event_count == 0
      assert status.transitions == []
      assert is_binary(status.waiting_for)
      assert status.waiting_for =~ "DHCP DISCOVER"
      assert status.stuck_for_ms >= 0
    end
  end

  describe "state machine" do
    test "advances forward through stages via PubSub events" do
      {:ok, _pid} = Tracker.ensure_started(@mac)
      topic = "provision:#{@normalized}"

      # DHCP discover
      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :dhcp, event: :discover_received, timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)
      assert Tracker.status(@mac).stage == :pxe_discover
      assert Tracker.status(@mac).waiting_for =~ "OFFER"

      # DHCP offer
      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :dhcp, event: :offer_sent, timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)
      assert Tracker.status(@mac).stage == :pxe_offer
      assert Tracker.status(@mac).waiting_for =~ "ACK"

      # DHCP ACK
      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :dhcp, event: :ack_sent, timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)
      assert Tracker.status(@mac).stage == :pxe_ack
      assert Tracker.status(@mac).waiting_for =~ "TFTP"

      # TFTP transfer
      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :tftp, event: "ipxe.efi", timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)
      assert Tracker.status(@mac).stage == :tftp_boot

      # iPXE chain request
      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :http, event: "GET /boot/ipxe?mac=#{@normalized}", timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)
      assert Tracker.status(@mac).stage == :ipxe_chain

      # cloud-init userdata
      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :http, event: "GET /boot/userdata?mac=#{@normalized}", timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)
      assert Tracker.status(@mac).stage == :cloud_init
      assert Tracker.status(@mac).waiting_for =~ "provisioned"

      # provisioned callback
      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :http, event: "POST /boot/provisioned?mac=#{@normalized}", timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)
      assert Tracker.status(@mac).stage == :provisioned
    end

    test "does not regress to earlier stages" do
      {:ok, _pid} = Tracker.ensure_started(@mac)
      topic = "provision:#{@normalized}"

      # advance to tftp_boot
      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :tftp, event: "ipxe.efi", timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)
      assert Tracker.status(@mac).stage == :tftp_boot

      # send an earlier-stage event (DHCP discover)
      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :dhcp, event: :discover_received, timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)

      # should still be at tftp_boot, not regressed
      assert Tracker.status(@mac).stage == :tftp_boot
      # but event should still be recorded
      assert Tracker.status(@mac).event_count == 2
    end

    test "provision_complete advances to :deployed and stops tracker" do
      {:ok, pid} = Tracker.ensure_started(@mac)
      ref = Process.monitor(pid)
      topic = "provision:#{@normalized}"

      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_complete, @mac})

      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}, 1000
    end
  end

  describe "attempt counting and holding pattern" do
    test "counts retries at the same stage" do
      {:ok, _pid} = Tracker.ensure_started(@mac)
      topic = "provision:#{@normalized}"

      # advance to cloud_init stage
      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :http, event: "GET /boot/userdata?mac=#{@normalized}", timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)
      assert Tracker.status(@mac).stage == :cloud_init
      assert Tracker.status(@mac).attempts == 0

      # cloud-init retries hitting vendor-data (same stage, doesn't advance)
      for _i <- 1..5 do
        Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
          subsystem: :http, event: "GET /configs/#{@normalized}/vendor-data", timestamp: DateTime.utc_now()
        }})
      end
      Process.sleep(50)

      status = Tracker.status(@mac)
      assert status.stage == :cloud_init
      assert status.attempts == 5
    end

    test "attempts reset to zero on stage advance" do
      {:ok, _pid} = Tracker.ensure_started(@mac)
      topic = "provision:#{@normalized}"

      # advance to cloud_init
      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :http, event: "GET /boot/userdata?mac=#{@normalized}", timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)

      # pile up retries
      for _i <- 1..3 do
        Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
          subsystem: :http, event: "GET /configs/#{@normalized}/vendor-data", timestamp: DateTime.utc_now()
        }})
      end
      Process.sleep(50)
      assert Tracker.status(@mac).attempts == 3

      # advance to provisioned ... attempts reset
      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :http, event: "POST /boot/provisioned?mac=#{@normalized}", timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)

      status = Tracker.status(@mac)
      assert status.stage == :provisioned
      assert status.attempts == 0
    end

    test "transitions record held_for_ms and attempts_at_stage" do
      {:ok, _pid} = Tracker.ensure_started(@mac)
      topic = "provision:#{@normalized}"

      # advance through two stages
      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :dhcp, event: :discover_received, timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)

      # send a retry at pxe_discover
      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :dhcp, event: :discover_received, timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)

      # now advance to pxe_offer
      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :dhcp, event: :offer_sent, timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)

      status = Tracker.status(@mac)
      # second transition (pxe_discover → pxe_offer) should record the retry
      transitions = status.transitions
      assert length(transitions) == 2

      second = Enum.at(transitions, 1)
      assert second.from == :pxe_discover
      assert second.to == :pxe_offer
      assert second.attempts_at_stage == 1
      assert is_integer(second.held_for_ms)
      assert second.held_for_ms >= 0
    end

    test "stuck_for_ms increases while holding at a stage" do
      {:ok, _pid} = Tracker.ensure_started(@mac)

      status1 = Tracker.status(@mac)
      Process.sleep(100)
      status2 = Tracker.status(@mac)

      assert status2.stuck_for_ms > status1.stuck_for_ms
    end
  end

  describe "post-provisioned stage transitions (rebooting → cloud_init_target → deployed)" do
    # Helper: advance tracker to :provisioned stage
    defp advance_to_provisioned(topic) do
      events = [
        %{subsystem: :dhcp,  event: :discover_received},
        %{subsystem: :dhcp,  event: :offer_sent},
        %{subsystem: :dhcp,  event: :ack_sent},
        %{subsystem: :tftp,  event: "ipxe.efi"},
        %{subsystem: :http,  event: "GET /boot/ipxe?mac=aabbccddee10"},
        %{subsystem: :http,  event: "GET /boot/userdata?mac=aabbccddee10"},
        %{subsystem: :http,  event: "POST /boot/provisioned?mac=aabbccddee10"},
      ]

      Enum.each(events, fn e ->
        Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, Map.put(e, :timestamp, DateTime.utc_now())})
        Process.sleep(30)
      end)
    end

    test "DHCP DISCOVER at :provisioned advances to :rebooting (not :pxe_discover)" do
      {:ok, _pid} = Tracker.ensure_started(@mac)
      topic = "provision:#{@normalized}"

      advance_to_provisioned(topic)
      assert Tracker.status(@mac).stage == :provisioned

      # target OS reboots and sends DHCP DISCOVER
      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :dhcp, event: :discover_received, timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)

      assert Tracker.status(@mac).stage == :rebooting
      assert Tracker.status(@mac).waiting_for =~ "/meta-data"
    end

    test "GET /meta-data at :rebooting advances to :cloud_init_target" do
      {:ok, _pid} = Tracker.ensure_started(@mac)
      topic = "provision:#{@normalized}"

      advance_to_provisioned(topic)
      # trigger reboot
      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :dhcp, event: :discover_received, timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)
      assert Tracker.status(@mac).stage == :rebooting

      # target OS cloud-init fetches meta-data
      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :http, event: "GET /meta-data", timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)

      assert Tracker.status(@mac).stage == :cloud_init_target
      assert Tracker.status(@mac).waiting_for =~ "/boot/deployed"
    end

    test "POST /boot/deployed at :cloud_init_target advances to :deployed" do
      {:ok, _pid} = Tracker.ensure_started(@mac)
      topic = "provision:#{@normalized}"

      advance_to_provisioned(topic)
      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :dhcp, event: :discover_received, timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)
      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :http, event: "GET /meta-data", timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)
      assert Tracker.status(@mac).stage == :cloud_init_target

      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :http, event: "POST /boot/deployed?mac=#{@normalized}", timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)

      assert Tracker.status(@mac).stage == :deployed
    end

    test "full pipeline :idle → :deployed without skipping stages" do
      {:ok, _pid} = Tracker.ensure_started(@mac)
      topic = "provision:#{@normalized}"

      advance_to_provisioned(topic)
      assert Tracker.status(@mac).stage == :provisioned

      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :dhcp, event: :discover_received, timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)
      assert Tracker.status(@mac).stage == :rebooting

      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :http, event: "GET /meta-data", timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)
      assert Tracker.status(@mac).stage == :cloud_init_target

      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :http, event: "POST /boot/deployed?mac=#{@normalized}", timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)
      assert Tracker.status(@mac).stage == :deployed

      # all 10 transitions recorded (idle through deployed)
      transitions = Tracker.status(@mac).transitions
      stages_in_order = Enum.map(transitions, & &1.to)
      assert stages_in_order == [
        :pxe_discover, :pxe_offer, :pxe_ack, :tftp_boot,
        :ipxe_chain, :cloud_init, :provisioned,
        :rebooting, :cloud_init_target, :deployed
      ]
    end

    test "DHCP DISCOVER at :rebooting counts as retry, not regression to :pxe_discover" do
      {:ok, _pid} = Tracker.ensure_started(@mac)
      topic = "provision:#{@normalized}"

      advance_to_provisioned(topic)
      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :dhcp, event: :discover_received, timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)
      assert Tracker.status(@mac).stage == :rebooting

      # additional DHCP discovers (target OS retries) ... should count as attempts, not regress
      for _i <- 1..3 do
        Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
          subsystem: :dhcp, event: :discover_received, timestamp: DateTime.utc_now()
        }})
      end
      Process.sleep(50)

      status = Tracker.status(@mac)
      assert status.stage == :rebooting
      assert status.attempts == 3
    end

    test "GET /meta-data at :cloud_init counts as retry, not advancing to :cloud_init_target" do
      {:ok, _pid} = Tracker.ensure_started(@mac)
      topic = "provision:#{@normalized}"

      # advance to :cloud_init
      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :http, event: "GET /boot/userdata?mac=#{@normalized}", timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)
      assert Tracker.status(@mac).stage == :cloud_init

      # Alpine cloud-init fetches meta-data ... should count as attempts, not jump to :cloud_init_target
      for _i <- 1..4 do
        Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
          subsystem: :http, event: "GET /meta-data", timestamp: DateTime.utc_now()
        }})
      end
      Process.sleep(50)

      status = Tracker.status(@mac)
      assert status.stage == :cloud_init
      assert status.attempts == 4
    end
  end

  describe "baton pass definitions" do
    test "every stage has a baton pass definition" do
      for stage <- Tracker.stages() do
        baton = Tracker.baton_for(stage)
        assert baton != nil, "missing baton pass for #{stage}"
        assert Map.has_key?(baton, :description), "missing description for #{stage}"
        assert Map.has_key?(baton, :match), "missing match for #{stage}"
      end
    end

    test "baton_passes/0 returns all definitions" do
      all = Tracker.baton_passes()
      assert map_size(all) == length(Tracker.stages())
    end

    test "deployed stage has nil match (terminal)" do
      baton = Tracker.baton_for(:deployed)
      assert baton.match == nil
    end

    test "status shows waiting_for as human readable string" do
      {:ok, _pid} = Tracker.ensure_started(@mac)
      status = Tracker.status(@mac)

      assert is_binary(status.waiting_for)
      assert String.length(status.waiting_for) > 0
    end
  end

  describe "IEx introspection" do
    test "force_stage bypasses forward-only validation and resets attempts" do
      {:ok, pid} = Tracker.ensure_started(@mac)

      assert {:ok, :idle, :provisioned} = Tracker.force_stage(pid, :provisioned)
      status = Tracker.status(@mac)
      assert status.stage == :provisioned
      assert status.attempts == 0

      # can force backwards too
      assert {:ok, :provisioned, :tftp_boot} = Tracker.force_stage(pid, :tftp_boot)
      assert Tracker.status(@mac).stage == :tftp_boot
    end

    test "inject_event adds to event log and may advance stage" do
      {:ok, pid} = Tracker.ensure_started(@mac)

      Tracker.inject_event(pid, %{
        subsystem: :dhcp,
        event: :discover_received,
        timestamp: DateTime.utc_now()
      })

      Process.sleep(50)
      status = Tracker.status(@mac)
      assert status.stage == :pxe_discover
      assert status.event_count == 1

      # verify the injected flag
      [event] = status.last_events
      assert event.injected == true
    end

    test ":sys.get_state returns tracker struct with stage timing" do
      {:ok, pid} = Tracker.ensure_started(@mac)
      state = :sys.get_state(pid)

      assert %Metadata.Provision.Tracker{} = state
      assert state.stage == :idle
      assert state.attempts == 0
      assert %DateTime{} = state.stage_entered_at
      assert state.mac == "AA:BB:CC:DD:EE:10"
    end

    test "status includes transitions log with timing" do
      {:ok, _pid} = Tracker.ensure_started(@mac)
      topic = "provision:#{@normalized}"

      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :dhcp, event: :discover_received, timestamp: DateTime.utc_now()
      }})
      Phoenix.PubSub.broadcast(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :dhcp, event: :ack_sent, timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)

      status = Tracker.status(@mac)

      assert length(status.transitions) == 2
      [first, second] = status.transitions
      assert first.from == :idle
      assert first.to == :pxe_discover
      assert is_integer(first.held_for_ms)
      assert second.from == :pxe_discover
      assert second.to == :pxe_ack
    end

    test "list_active returns all running trackers" do
      {:ok, _} = Tracker.ensure_started(@mac)
      {:ok, _} = Tracker.ensure_started("11:22:33:44:55:66")

      active = Tracker.list_active()
      assert length(active) >= 2

      # cleanup
      case Tracker.lookup("11:22:33:44:55:66") do
        pid when is_pid(pid) ->
          DynamicSupervisor.terminate_child(Metadata.Provision.TrackerSupervisor, pid)
        nil -> :ok
      end
    end

    test "stages/0 returns the ordered stage list" do
      stages = Tracker.stages()
      assert hd(stages) == :idle
      assert List.last(stages) == :deployed
      assert :provisioned in stages
    end
  end

  describe "terminate cleanup" do
    test "terminate unsubscribes from PubSub topics" do
      {:ok, pid} = Tracker.ensure_started(@mac)
      topic = "provision:#{@normalized}"

      # also subscribe ourselves so we can detect post-death broadcasts
      Phoenix.PubSub.subscribe(Metadata.PubSub, topic)

      # verify the tracker is subscribed by broadcasting and seeing it advance
      Phoenix.PubSub.broadcast!(Metadata.PubSub, topic, {:provision_event, %{
        subsystem: :dhcp, event: :discover_received, timestamp: DateTime.utc_now()
      }})
      Process.sleep(50)
      assert Tracker.status(@mac).stage == :pxe_discover

      # now kill the tracker
      DynamicSupervisor.terminate_child(Metadata.Provision.TrackerSupervisor, pid)
      Process.sleep(50)

      # tracker is gone
      assert Tracker.lookup(@mac) == nil

      # broadcast again ... only we should receive it (tracker unsubscribed in terminate)
      Phoenix.PubSub.broadcast!(Metadata.PubSub, topic, {:post_terminate_check, :sentinel})
      assert_receive {:post_terminate_check, :sentinel}, 500

      Phoenix.PubSub.unsubscribe(Metadata.PubSub, topic)
    end

    test "provision_complete stops tracker normally" do
      {:ok, pid} = Tracker.ensure_started(@mac)
      ref = Process.monitor(pid)

      # advance to deployed via provision_complete
      Phoenix.PubSub.broadcast!(
        Metadata.PubSub,
        "provision:#{@normalized}",
        {:provision_complete, @normalized}
      )

      # tracker should stop with :normal
      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}, 2000

      # wait for Registry to deregister after process death
      Process.sleep(50)
      assert Tracker.lookup(@mac) == nil
    end

    test "tracker unsubscribes on provision_complete" do
      {:ok, _pid} = Tracker.ensure_started(@mac)
      topic = "provision:#{@normalized}"

      # subscribe ourselves as control
      Phoenix.PubSub.subscribe(Metadata.PubSub, topic)

      Phoenix.PubSub.broadcast!(Metadata.PubSub, topic, {:provision_complete, @normalized})

      # we receive it
      assert_receive {:provision_complete, _}, 1000
      Process.sleep(100)

      # tracker is dead ... broadcast again, only we should get it
      Phoenix.PubSub.broadcast!(Metadata.PubSub, topic, {:after_complete_check, :test})
      assert_receive {:after_complete_check, :test}, 500

      Phoenix.PubSub.unsubscribe(Metadata.PubSub, topic)
    end
  end
end
