defmodule Aesir.ZoneServer.Script.RemoteLookupDistributedTest do
  use ExUnit.Case, async: false
  use Mimic

  import Aesir.TestWait
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Cluster
  alias Aesir.Commons.Cluster.Entry
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.Config.ServerInfo
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDefinition
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemGroups
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemGroups.Entry, as: GroupEntry
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemGroups.Group
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemGroups.SubGroup
  alias Aesir.ZoneServer.Mmo.ItemManagement.Items
  alias Aesir.ZoneServer.Mmo.ItemManagement.RandomOptions
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Npc.Session, as: NpcSession
  alias Aesir.ZoneServer.PeerSession
  alias Aesir.ZoneServer.Placement
  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Script.Dsl
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry
  alias Aesir.ZoneServer.ZonePeer

  @moduletag :distributed
  @moduletag :capture_log

  @item 501
  @hand_r 9

  setup :set_mimic_from_context

  setup_all do
    far = "far_#{System.unique_integer([:positive])}"
    near = "near_#{System.unique_integer([:positive])}"
    peer = ZonePeer.start(cluster_id: ServerInfo.cluster_id(), maps: [far])

    on_exit(fn ->
      Owner.set_guard(false)
      Placement.reload(maps: [])
      Enum.each([far, near], &:ets.delete(EtsTable.table_for(:map_cache), &1))
    end)

    :ok = Placement.reload(config: [], maps: [far], castle_maps: [])

    for name <- [far, near], target <- [node(), peer] do
      :erpc.call(target, :ets, :insert, [
        EtsTable.table_for(:map_cache),
        {name, MapData.new(name, 40, 40)}
      ])
    end

    assert_eventually(fn -> Owner.lookup(far) == {:remote, peer} end, 20_000)
    {:ok, peer: peer, far: far, near: near}
  end

  setup %{peer: peer, far: far, near: near} do
    stub(Items, :by_id, fn
      @item -> {:ok, %ItemDefinition{id: @item, aegis_name: "P", name: "P", type: :healing}}
      _other -> :error
    end)

    worn = %InventoryItem{
      nameid: 1101,
      amount: 1,
      equip: 2,
      random_options: [%{id: 3, value: 7, param: 2}]
    }

    remote = player(far, %{0 => worn, 1 => %InventoryItem{nameid: @item, amount: 4}})
    session = PeerSession.start(peer, remote)

    assert_eventually(
      fn -> Directory.by_account(remote.account_id) |> elem(0) == :ok end,
      20_000
    )

    own = player(near, %{})
    ctx = build(:script_ctx, game_state: own, session_pid: spawn_link_idle())
    {:ok, ctx: ctx, remote: remote, session: session}
  end

  defp player(map, inventory) do
    id = System.unique_integer([:positive])

    build(:player_state,
      character_id: id,
      account_id: id + 1_000_000_000,
      character_name: "Traveler#{id}",
      map_name: map,
      x: 20,
      y: 20,
      inventory: inventory
    )
  end

  defp spawn_link_idle, do: spawn_link(fn -> receive(do: (:stop -> :ok)) end)

  # The identity a lagging replica still holds after its session ended.
  defp ended(peer) do
    gone = player("nowhere", %{})
    pid = Node.spawn(peer, Function, :identity, [:done])
    assert_eventually(fn -> not :erpc.call(peer, Process, :alive?, [pid]) end)

    value = %{
      char_id: gone.character_id,
      account_id: gone.account_id,
      name: gone.character_name,
      folded: String.downcase(gone.character_name),
      pid: pid
    }

    key = {:player, ServerInfo.cluster_id(), gone.character_id}
    opts = [key: key, value: value, anchor: self()]
    {:ok, _entry} = DynamicSupervisor.start_child(Cluster.owner_supervisor(), {Entry, opts})
    gone
  end

  test "reads name, character id and account of a player on another zone", %{
    ctx: ctx,
    remote: remote,
    far: far
  } do
    id = remote.character_id
    account = remote.account_id

    assert Dsl.convertpcinfo(ctx, String.upcase(remote.character_name), 1) == id
    assert Dsl.convertpcinfo(ctx, account, 0) == remote.character_name
    assert Dsl.convertpcinfo(ctx, id, 2) == account
    assert Dsl.char_name(ctx, 0, id) == remote.character_name
    assert Dsl.char_name(ctx, 3, id) == far
    assert Dsl.count_item(ctx, @item, account) == 4
    assert Dsl.getequiprandomoption(ctx, @hand_r, 0, 1, id) == 7
    assert Dsl.getpcblock(ctx, account) == 0
  end

  test "item and block changes run in the target's own session", %{ctx: ctx, remote: remote} do
    id = remote.character_id
    account = remote.account_id
    stub(RandomOptions, :option, fn 3 -> {:ok, %{id: 3}} end)

    group = %Group{
      key: :box,
      subgroups: [
        %SubGroup{
          number: 1,
          algorithm: :random,
          entries: [%GroupEntry{item_id: @item, rate: 1, amount: 1}]
        }
      ]
    }

    stub(ItemGroups, :fetch, fn :box -> {:ok, group} end)

    assert Dsl.getitem2(ctx, @item, 2, 1, 0, 0, 0, 0, 0, 0, account) == ctx
    assert Dsl.delitem(ctx, @item, 3, account) == ctx
    assert Dsl.setpcblock(ctx, 0x020, 1, account) == ctx
    assert Dsl.setrandomoption(ctx, @hand_r, 0, 3, 9, 1, id) == {ctx, 1}
    assert Dsl.get_rand_group_item(ctx, :box, 1, 1, 0, id) == ctx

    assert_received {:peer_session, ^id, {:npc, {:script_apply, {:give_item2, @item, 2, _}}}}
    assert_received {:peer_session, ^id, {:npc, {:script_apply, {:delitem, @item, 3}}}}
    assert_received {:peer_session, ^id, {:npc, {:script_apply, {:set_pc_block, 0x020, true}}}}

    assert_received {:peer_session, ^id,
                     {:npc, {:script_apply, {:set_random_option, :right_hand, 0, _}}}}

    assert_received {:peer_session, ^id,
                     {:npc, {:script_apply, {:give_rand_group_items, [%{item_id: @item}]}}}}

    refute_received {:peer_session, _id, _request}
  end

  test "a target whose session ended keeps each command's offline answer", %{
    ctx: ctx,
    peer: peer
  } do
    gone = ended(peer)
    id = gone.character_id
    account = gone.account_id
    stub(RandomOptions, :option, fn 3 -> {:ok, %{id: 3}} end)

    for lookup <- [gone.character_name, account, id] do
      assert Dsl.convertpcinfo(ctx, lookup, 0) == ""
      assert Dsl.convertpcinfo(ctx, lookup, 1) == 0
    end

    assert Dsl.char_name(ctx, 0, id) == ""
    assert Dsl.count_item(ctx, @item, account) == 0
    assert Dsl.getequiprandomoption(ctx, @hand_r, 0, 1, id) == -1
    assert Dsl.getpcblock(ctx, account) == 0
    assert Dsl.getitem2(ctx, @item, 1, 1, 0, 0, 0, 0, 0, 0, account) == ctx
    assert Dsl.setpcblock(ctx, 0x020, 1, account) == ctx
    assert Dsl.setrandomoption(ctx, @hand_r, 0, 3, 9, 1, id) == {ctx, 0}
    assert Dsl.warpchar(ctx, "izlude", 1, 1, id) == ctx
    assert Dsl.attachrid(ctx, account) == {ctx, 0}
    assert {%Ctx{failures: [{:unitwarp, _}]}, 0} = Dsl.unitwarp(ctx, account, "this", 1, 1)

    assert {:script_end, %Ctx{status: {:error, :no_player}}} =
             catch_throw(Dsl.delitem(ctx, @item, 1, account))
  end

  test "a detached script attaches to a player on another zone", %{
    ctx: ctx,
    remote: remote,
    session: session
  } do
    id = remote.character_id
    detached = Ctx.detach(ctx)

    assert {%Ctx{char_id: ^id, session_pid: ^session, game_state: ^remote} = attached, 1} =
             Dsl.attachrid(detached, remote.account_id)

    assert_received {:peer_session, ^id, {:npc, {:attach_script, _pid, _gid, true}}}

    # The player moved: the script still holds the pid of the session it left.
    moved = %{attached | session_pid: spawn_link_idle()}
    assert {%Ctx{session_pid: ^session}, 1} = Dsl.attachrid(moved, remote.account_id, false)
    refute_received {:peer_session, ^id, {:npc, {:detach_script, _pid}}}
  end

  test "an attached timer starts and stops in the slot of a remote player", %{remote: remote} do
    id = remote.character_id
    gid = System.unique_integer([:positive])
    NpcRegistry.reload([])

    on_exit(fn ->
      NpcSession.stop(gid)
      :persistent_term.erase(NpcRegistry)
    end)

    :ok = NpcSession.init_timer(gid, id)
    npc = NpcSession.whereis(gid)
    assert_receive {:peer_session, ^id, {:npc, {:timer_start, ^gid, 0, ^npc}}}

    :ok = NpcSession.stop_timer(gid)
    assert_receive {:peer_session, ^id, {:npc, :timer_stop}}
  end

  test "player warps reach the session, with cells picked on the owner of the map", %{
    ctx: ctx,
    remote: remote,
    peer: peer,
    far: far
  } do
    id = remote.character_id
    Owner.set_guard(true)
    on_exit(fn -> Owner.set_guard(false) end)

    assert Dsl.warpchar(ctx, "izlude", 12, 13, id) == ctx
    assert_receive {:peer_session, ^id, {:movement, {:warp, "izlude", 12, 13}}}

    assert {^ctx, 0} = Dsl.unitwarp(ctx, remote.account_id, "this", 21, 22)
    assert_receive {:peer_session, ^id, {:movement, {:warp, ^far, 21, 22}}}

    :ok = :erpc.call(peer, Cell, :put, [far, 21, 22, :test, 1, [blocks_movement: true]])
    assert {^ctx, 0} = Dsl.unitwarp(ctx, remote.account_id, "this", 21, 22)
    assert_receive {:peer_session, ^id, {:movement, {:warp, ^far, x, y}}}
    assert {x, y} != {21, 22}
    assert abs(x - 21) <= 4 and abs(y - 22) <= 4

    assert {^ctx, 0} = Dsl.unitwarp(ctx, remote.account_id, "this", -1, -1)
    assert_receive {:peer_session, ^id, {:movement, {:warp, ^far, _x, _y}}}

    :ok = :erpc.call(peer, MapFlags, :set_runtime, [far, :noteleport, true])
    assert {^ctx, 1} = Dsl.unitwarp(ctx, remote.account_id, "this", 21, 23)
    :ok = :erpc.call(peer, MapFlags, :clear_runtime, [far, :noteleport])
    refute_received {:peer_session, _id, _request}
  end

  test "a map scan only takes the players of that map", %{ctx: ctx, near: near, far: far} do
    local = player(near, %{})
    :ok = UnitRegistry.register_player(local, self())
    :ok = SpatialIndex.add_player(local.character_id, 20, 20, near)

    on_exit(fn ->
      SpatialIndex.remove_player(local.character_id)
      UnitRegistry.unregister_player(local.character_id)
    end)

    assert Dsl.getmapusers(ctx, near) == 1

    assert Dsl.mapwarp(ctx, near, far, 0, 0) == ctx
    assert_receive {:"$gen_cast", {:movement, {:warp, ^far, _x, _y}}}

    assert Dsl.areawarp(ctx, near, 0, 0, 39, 39, far, 5, 6) == ctx
    assert_receive {:"$gen_cast", {:movement, {:warp, ^far, 5, 6}}}
    refute_received {:peer_session, _id, _request}
  end

  test "a monster warp to a map of another zone stays refused", %{ctx: ctx, near: near, far: far} do
    id = System.unique_integer([:positive])
    mob = build(:mob_state, instance_id: id, map_name: near, x: 10, y: 10)
    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    on_exit(fn -> UnitRegistry.unregister_unit(:mob, mob.instance_id) end)

    assert {%Ctx{failures: [{:unitwarp, :cross_map_mob_warp_unsupported}]}, 1} =
             Dsl.unitwarp(ctx, mob.instance_id, far, 10, 10)

    refute_received {:"$gen_cast", _warp}
  end
end
