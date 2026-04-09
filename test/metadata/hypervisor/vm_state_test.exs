defmodule Metadata.Hypervisor.VMStateTest do
  use ExUnit.Case, async: true

  alias Metadata.Hypervisor.VMState

  describe "normalize/1" do
    test "running → Running / running css class" do
      result = VMState.normalize("running")
      assert result.display == "Running"
      assert result.css_class == "running"
    end

    test "shut off → Stopped / stopped css class" do
      result = VMState.normalize("shut off")
      assert result.display == "Stopped"
      assert result.css_class == "stopped"
    end

    test "paused → Paused / paused css class" do
      result = VMState.normalize("paused")
      assert result.display == "Paused"
      assert result.css_class == "paused"
    end

    test "crashed → Crashed / error css class" do
      result = VMState.normalize("crashed")
      assert result.display == "Crashed"
      assert result.css_class == "error"
    end

    test "died → Died / error css class" do
      result = VMState.normalize("died")
      assert result.css_class == "error"
    end

    test "pmsuspended → Suspended / suspended css class" do
      result = VMState.normalize("pmsuspended")
      assert result.display == "Suspended"
      assert result.css_class == "suspended"
    end

    test "in shutdown → Shutting Down / paused css class" do
      result = VMState.normalize("in shutdown")
      assert result.display == "Shutting Down"
      assert result.css_class == "paused"
    end

    test "unknown state returns the raw state as display and unknown css class" do
      result = VMState.normalize("some-future-state")
      assert result.display == "some-future-state"
      assert result.css_class == "unknown"
    end

    test "handles leading/trailing whitespace" do
      result = VMState.normalize("  running  ")
      assert result.display == "Running"
    end

    test "is case-insensitive" do
      result = VMState.normalize("RUNNING")
      assert result.display == "Running"
    end

    test "returns map with display and css_class keys" do
      result = VMState.normalize("running")
      assert Map.has_key?(result, :display)
      assert Map.has_key?(result, :css_class)
    end

    test "handles nil gracefully" do
      result = VMState.normalize(nil)
      assert result.css_class == "unknown"
    end
  end
end
