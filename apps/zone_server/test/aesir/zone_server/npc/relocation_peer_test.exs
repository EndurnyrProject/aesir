defmodule Aesir.ZoneServer.Npc.RelocationPeerTest do
  use ExUnit.Case, async: false
  import Aesir.TestWait
  alias Aesir.ZoneServer.Config.ServerInfo
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Npc.MoveTarget
  alias Aesir.ZoneServer.Npc.Registry
  alias Aesir.ZoneServer.Npc.Relocation
  alias Aesir.ZoneServer.Placement
  alias Aesir.ZoneServer.RelocationPeer
  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Script.Dsl
  alias Aesir.ZoneServer.ZonePeer

  @moduletag :distributed
  @tag :capture_log
  test "a lost write reply never replays the move" do
    map = "prontera"
    peer = ZonePeer.start(cluster_id: ServerInfo.cluster_id(), maps: [map])
    on_exit(fn -> Placement.reload(maps: []) end)
    Placement.reload(config: [], maps: [map], castle_maps: [])
    assert_eventually(fn -> Owner.lookup(map) == {:remote, peer} end, 10_000)
    :erpc.call(peer, Application, :load, [:zone_server])
    :erpc.call(peer, MapCache, :init, [])
    {:ok, pid} = :erpc.call(peer, GenServer, :start, [RelocationPeer, {map, self()}])

    {module, p} =
      Enum.find(Registry.entries(), fn {_, p} -> p.map == map and p.unique_name != "" end)

    target = {:script, Registry.entity_id(p), map}
    assert {:ok, ^p} = :erpc.call(peer, MoveTarget, :base, [target])
    ctx = Ctx.detached(module, Registry.entity_id(p))
    task = Task.async(fn -> Dsl.movenpc(ctx, p.move_name, 14, 15, 2) end)
    assert_receive {:committed, ^pid}, 3000
    send(pid, :release)
    assert Task.await(task) == ctx
    assert Dsl.getmapxy(ctx, :npc) == {map, 14, 15}
    assert {:ok, %{x: 14, y: 15}} = Relocation.current(target)

    task =
      Task.async(fn ->
        Owner.call(map, Relocation, :write, [target, 22, 23, nil], kind: :write, timeout: 300)
      end)

    assert_receive {:committed, ^pid}, 3000
    assert Task.await(task) == {:error, :unconfirmed}
    send(pid, :release)
    assert {:ok, %{x: 22, y: 23, dir: 2}} = Relocation.current(target)
    :sys.get_state(pid)
    refute_received {:committed, ^pid}
    assert Relocation.snapshot(map) == %{}
  end
end
