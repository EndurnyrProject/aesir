defmodule Aesir.ZoneServer.Map.FlagOwnerDistributedTest do
  use ExUnit.Case, async: false

  alias Aesir.Commons.Cluster
  alias Aesir.Commons.Cluster.Entry
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Placement
  alias Aesir.ZoneServer.ZonePeer

  @moduletag :distributed

  test "reads follow the serving overlay and fall back to static flags after ownership is lost" do
    map = "flag_#{System.unique_integer([:positive])}"
    stopped = "aldeg_cas01"
    maps = [map, stopped]
    peer = ZonePeer.start(cluster_id: map, maps: maps, zones: %{"absent" => [stopped]})

    {:ok, _tables} =
      :erpc.call(peer, DynamicSupervisor, :start_child, [Cluster.owner_supervisor(), EtsTable])

    on_exit(fn ->
      Owner.set_guard(false)
      Placement.reload(maps: [])
    end)

    :ok = Placement.reload(config: [], maps: maps, castle_maps: [])

    for name <- maps do
      opts = [key: Owner.cluster_key(name), value: %{node: peer, zone: nil}, anchor: self()]
      {:ok, _entry} = DynamicSupervisor.start_child(Cluster.owner_supervisor(), {Entry, opts})
    end

    for guard <- [false, true] do
      Owner.set_guard(guard)
      :ok = :erpc.call(peer, Owner, :set_guard, [guard])
      :ok = :erpc.call(peer, MapFlags, :set_runtime, [map, :nosave, true])
      assert MapFlags.get(map, :nosave)
      :ok = :erpc.call(peer, MapFlags, :set_runtime, [map, :nosave, false])
      refute MapFlags.get(map, :nosave)
      assert Owner.lookup(stopped) == {:remote, peer}
      assert MapFlags.get(stopped, :nosave)
    end

    assert_raise ArgumentError, fn -> MapFlags.set_runtime(map, :nosave, true) end
    assert_raise ArgumentError, fn -> MapFlags.clear_runtime(map, :nosave) end
  end
end
