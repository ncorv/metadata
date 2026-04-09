defmodule Metadata.Hypervisor.VMParserTest do
  use ExUnit.Case, async: true

  alias Metadata.Hypervisor.VMParser

  @sample_output """
   Id   Name            State
  --------------------------------------
   1    ubuntu-vm       running
   2    debian-vm       running
   -    stopped-vm      shut off
   -    paused-vm       paused
   -    crashed-vm      crashed
  """

  describe "parse/1" do
    test "returns a list of VM maps from typical virsh output" do
      vms = VMParser.parse(@sample_output)
      assert length(vms) == 5
    end

    test "parses running VMs with numeric ID" do
      vms = VMParser.parse(@sample_output)
      ubuntu = Enum.find(vms, &(&1.name == "ubuntu-vm"))

      assert ubuntu.id == "1"
      assert ubuntu.name == "ubuntu-vm"
      assert ubuntu.state == "running"
    end

    test "parses stopped VMs with dash ID" do
      vms = VMParser.parse(@sample_output)
      stopped = Enum.find(vms, &(&1.name == "stopped-vm"))

      assert stopped.id == "-"
      assert stopped.state == "shut off"
    end

    test "includes display_state and css_class fields" do
      vms = VMParser.parse(@sample_output)
      running = Enum.find(vms, &(&1.name == "ubuntu-vm"))

      assert running.display_state == "Running"
      assert running.css_class == "running"
    end

    test "maps 'shut off' state to Stopped display" do
      vms = VMParser.parse(@sample_output)
      stopped = Enum.find(vms, &(&1.name == "stopped-vm"))

      assert stopped.display_state == "Stopped"
      assert stopped.css_class == "stopped"
    end

    test "maps 'paused' state correctly" do
      vms = VMParser.parse(@sample_output)
      paused = Enum.find(vms, &(&1.name == "paused-vm"))

      assert paused.display_state == "Paused"
      assert paused.css_class == "paused"
    end

    test "maps 'crashed' state to error" do
      vms = VMParser.parse(@sample_output)
      crashed = Enum.find(vms, &(&1.name == "crashed-vm"))

      assert crashed.css_class == "error"
    end

    test "returns empty list when no VMs are listed" do
      output = """
       Id   Name   State
      -------------------
      """

      assert VMParser.parse(output) == []
    end

    test "returns empty list for empty string" do
      assert VMParser.parse("") == []
    end

    test "returns empty list for nil" do
      assert VMParser.parse(nil) == []
    end

    test "handles output with only a header line (no separator yet)" do
      output = " Id   Name   State\n"
      assert VMParser.parse(output) == []
    end

    test "ignores blank lines between VMs" do
      output = """
       Id   Name   State
      -------------------
       1    vm-a   running

       -    vm-b   shut off
      """

      vms = VMParser.parse(output)
      assert length(vms) == 2
    end

    test "handles single VM" do
      output = """
       Id   Name    State
      --------------------
       1    solo    running
      """

      vms = VMParser.parse(output)
      assert length(vms) == 1
      assert hd(vms).name == "solo"
    end

    test "each VM map has required keys" do
      vms = VMParser.parse(@sample_output)
      required_keys = [:id, :name, :state, :display_state, :css_class]

      for vm <- vms do
        for key <- required_keys do
          assert Map.has_key?(vm, key), "VM map missing key: #{key}"
        end
      end
    end
  end
end
