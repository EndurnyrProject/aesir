defmodule Aesir.ZoneServer.Map.OwnerCallTest do
  # Replaces the node's placement table.
  use ExUnit.Case, async: false

  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Placement

  setup do
    on_exit(fn -> Placement.reload(maps: []) end)
    Placement.reload(config: [], maps: ["placed"], castle_maps: [])
    :ok
  end

  test "unplaced and locally served maps run in the calling process" do
    {:ok, _owner} = Registry.register(Aesir.ZoneServer.MapRegistry, {:unit, "placed"}, nil)
    assert Owner.call("placed.gat", :erlang, :self, []) == {:ok, self()}
    assert Owner.call("fixture", :erlang, :self, []) == {:ok, self()}
  end

  test "a down map never executes, even on a stale owner's node" do
    assert {:error, :map_unavailable} = Owner.call("placed", :erlang, :error, [:ran])
    assert {:error, :not_owner} = Owner.run_local("placed", :erlang, :error, [:ran])
  end
end
