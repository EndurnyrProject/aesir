defmodule Aesir.ZoneServer.Map.Unit.ContentsTest do
  # Replaces the node-wide NPC registry.
  use Aesir.DataCase, async: false

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.BossRespawn
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Map.Unit.Contents
  alias Aesir.ZoneServer.Mmo.ItemDrop.GroundItemStore
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager, as: SkillUnitManager
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.WaitingRoom
  alias Aesir.ZoneServer.Mmo.Woe.CastleDb
  alias Aesir.ZoneServer.Mmo.Woe.CastleStore
  alias Aesir.ZoneServer.Mmo.Woe.Persistence
  alias Aesir.ZoneServer.Npc.Registry
  alias Aesir.ZoneServer.Npc.Session, as: NpcSession
  alias Aesir.ZoneServer.Placement
  alias Aesir.ZoneServer.Script.Vars
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @swept "contents_swept"
  @kept "contents_kept"

  defmodule InitNpc do
    @moduledoc false
    defmacro __using__(spawn) do
      quote do
        use Aesir.ZoneServer.Npc, spawn: unquote(spawn)

        @impl true
        def on_talk(ctx), do: ctx

        @impl true
        def on_event("OnInit", ctx) do
          send(:contents_probe, {:initialized, ctx.npc_gid})
          ctx
        end
      end
    end
  end

  defmodule SweptNpc do
    use InitNpc, [%{map: "contents_swept", x: 1, y: 1, sprite: 58, name: "Swept"}]
  end

  defmodule KeptNpc do
    use InitNpc, [%{map: "contents_kept", x: 1, y: 1, sprite: 58, name: "Kept"}]
  end

  defmodule BothNpc do
    use InitNpc, [
      %{map: "contents_swept", x: 2, y: 2, sprite: 58, name: "BothA"},
      %{map: "contents_kept", x: 2, y: 2, sprite: 58, name: "BothB"}
    ]
  end

  defmodule FloatingNpc do
    use InitNpc, [%{name: "ContentsFloating", unique_name: "ContentsFloating"}]
  end

  setup :setup_ets_tables

  setup do
    for map <- [@swept, @kept] do
      :ets.insert(EtsTable.table_for(:map_cache), {map, MapData.new(map, 8, 8)})
    end

    manager =
      start_supervised!(
        {SkillUnitManager, name: nil, schedule_tick: fn _pid, _interval -> :ok end}
      )

    Process.put({SkillUnitManager, :server}, manager)
    Aesir.TestProbe.register!(:contents_probe)
    on_exit(fn -> :persistent_term.erase(Registry) end)
    on_exit(fn -> :persistent_term.erase(BossRespawn) end)
    Registry.reload([SweptNpc, KeptNpc, BothNpc, FloatingNpc])
    :ok
  end

  describe "sweep/1" do
    test "leaves no row of the map in any map-owned or NPC-owned table and stops its NPC sessions" do
      [gid | _rest] = swept_gids = Registry.gids_on(@swept)
      [kept_gid | _] = Registry.gids_on(@kept)

      item = build(:ground_item)
      GroundItemStore.put(@swept, item)
      :ok = MapFlags.set_runtime(@swept, :gvg, true)
      :ok = SpatialIndex.add_unit(:mob, 9001, 3, 3, @swept)
      :ok = UnitRegistry.register_unit(:mob, 9001, MobState, build(:mob_state), nil)

      session = NpcSession.ensure_started(gid)
      kept_session = NpcSession.ensure_started(kept_gid)
      :ok = NpcSession.set_enabled(gid, false)
      :ok = WaitingRoom.create(gid, "room", 5, 0, "", 0, 0, 0)
      ref = Process.monitor(session)

      assert :ok = Contents.sweep(@swept)

      assert {:error, :gone} = GroundItemStore.get(@swept, item.id)
      refute MapFlags.get(@swept, :gvg)
      assert SpatialIndex.get_units_on_map(:mob, @swept) == []
      assert {:error, :not_found} = UnitRegistry.get_unit(:mob, 9001)

      assert_receive {:DOWN, ^ref, :process, ^session, _reason}
      assert Process.alive?(kept_session)

      for swept_gid <- swept_gids, table <- [:npc_session_flags, :npc_display_overrides] do
        assert :ets.lookup(table, swept_gid) == []
      end

      assert WaitingRoom.get(gid) == :error
    end

    test "keeps a player's rows and another map's rows" do
      player = %PlayerState{character_id: 7001, map_name: @swept}
      :ok = SpatialIndex.add_player(7001, 4, 4, @swept)
      :ok = UnitRegistry.register_unit(:player, 7001, PlayerState, player, self())
      :ok = SpatialIndex.add_unit(:mob, 9002, 3, 3, @kept)
      other = build(:ground_item)
      GroundItemStore.put(@kept, other)

      assert :ok = Contents.sweep(@swept)

      assert SpatialIndex.get_players_on_map(@swept) == [7001]
      assert {:ok, _player} = UnitRegistry.get_unit(:player, 7001)
      assert SpatialIndex.get_units_on_map(:mob, @kept) == [9002]
      assert {:ok, _item} = GroundItemStore.get(@kept, other.id)
    end

    test "clears the . variables of a module placed only on the map and keeps those of a module placed on two maps" do
      for module <- [SweptNpc, KeptNpc, BothNpc] do
        :ok = Vars.put_npc({:npc, module.npc_id()}, "count", 3)
      end

      assert :ok = Contents.sweep(@swept)

      assert Vars.get_npc({:npc, SweptNpc.npc_id()}, "count", 0) == 0
      assert Vars.get_npc({:npc, KeptNpc.npc_id()}, "count", 0) == 3
      assert Vars.get_npc({:npc, BothNpc.npc_id()}, "count", 0) == 3
    end

    test "drops the statuses of the map's own units" do
      :ok = SpatialIndex.add_unit(:mob, 9003, 3, 3, @swept)
      :ok = StatusStorage.apply_status(:mob, 9003, :sc_stun)

      assert :ok = Contents.sweep(@swept)

      refute StatusStorage.has_status?(:mob, 9003, :sc_stun)
    end
  end

  describe "prepare/1" do
    setup do
      previous = Application.get_env(:zone_server, :inline_persistence)
      Application.put_env(:zone_server, :inline_persistence, true)

      on_exit(fn ->
        case previous do
          nil -> Application.delete_env(:zone_server, :inline_persistence)
          value -> Application.put_env(:zone_server, :inline_persistence, value)
        end
      end)
    end

    test "hydrates a castle map's row from the database" do
      [castle, other | _rest] = CastleDb.all()
      :ok = Persistence.persist(castle.id, 42)
      :ok = Persistence.persist(other.id, 43)

      assert :ok = Contents.prepare([castle.map, @kept])

      assert CastleStore.owner(castle.id) == 42
      assert CastleStore.owner(other.id) == nil
    end

    test "waits for the writes in flight before it reads the castle rows" do
      [castle | _rest] = CastleDb.all()
      test = self()

      {:ok, writer} =
        Task.Supervisor.start_child(Aesir.ZoneServer.TaskSupervisor, fn ->
          receive do: (:finish -> send(test, :written))
        end)

      Process.send_after(writer, :finish, 150)

      assert :ok = Contents.prepare([castle.map])

      assert_received :written
    end

    test "on a castle that was never owned leaves its neutral row" do
      [castle | _rest] = CastleDb.all()

      assert :ok = Contents.prepare([castle.map])

      assert %{owner_guild_id: nil, siege_active?: false} = CastleStore.get(castle.id)
      assert [_row] = :ets.lookup(EtsTable.table_for(:castle_states), castle.id)
    end
  end

  test "activate/1 runs only the given maps' OnInit handlers" do
    swept = Registry.gids_on(@swept)
    [floating] = Registry.gids_on(nil)

    assert :ok = Contents.activate([@swept])

    for gid <- swept, do: assert_receive({:initialized, ^gid})
    refute_receive {:initialized, _other}

    assert :ok = Contents.activate([Placement.world()])

    assert_receive {:initialized, ^floating}
    refute_receive {:initialized, _other}
  end

  test "worker/1 is the coordinator for a map" do
    assert %{start: {Coordinator, :start_link, [[map_name: @swept]]}} = Contents.worker(@swept)
    assert Contents.worker(Placement.world()) == nil
  end
end
