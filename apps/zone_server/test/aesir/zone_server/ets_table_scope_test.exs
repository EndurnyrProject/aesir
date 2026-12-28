defmodule Aesir.ZoneServer.EtsTableScopeTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.EtsTable.Scopes
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.ItemDrop.GroundItemStore
  alias Aesir.ZoneServer.Mmo.Woe.CastleDb
  alias Aesir.ZoneServer.Mmo.Woe.CastleStore
  alias Aesir.ZoneServer.Npc.Session, as: NpcSession
  alias Aesir.ZoneServer.Npc.SessionSupervisor
  alias Aesir.ZoneServer.Npc.Touch
  alias Aesir.ZoneServer.Unit.Movement

  setup :setup_ets_tables

  defp owned_by(pid),
    do: for(t <- :ets.all(), :ets.info(t, :owner) == pid, do: :ets.info(t, :name))

  test "every runtime table declares a scope" do
    owner = :ets.info(EtsTable.table_for(:map_cache), :owner)
    declared = for {table, _scope} <- Scopes.shared(), do: EtsTable.table_for(table)

    assert Enum.sort(owned_by(owner)) == Enum.sort(declared)

    npc_declared = for {table, _scope} <- Scopes.npc(), do: table

    assert Enum.sort(owned_by(Process.whereis(SessionSupervisor))) == Enum.sort(npc_declared)
  end

  test "every map-owned and NPC-owned scope names a function that clears it" do
    for {table, {kind, {module, function}}} <- Scopes.shared() ++ Scopes.npc() do
      assert kind in [:map_owned, :npc_owned]
      Code.ensure_loaded!(module)

      assert function_exported?(module, function, 1),
             "#{inspect(table)}: #{inspect(module)}.#{function}/1 is not exported"
    end
  end

  describe "clearing a map removes only that map's rows" do
    test "ground items" do
      here = build(:ground_item)
      there = build(:ground_item)
      GroundItemStore.put("prontera", here)
      GroundItemStore.put("izlude", there)

      assert :ok = GroundItemStore.clear_map("prontera")

      assert {:error, :gone} = GroundItemStore.get("prontera", here.id)
      assert {:ok, _item} = GroundItemStore.get("izlude", there.id)
    end

    test "dynamic cells" do
      for map <- ["cleared", "kept"] do
        :ets.insert(EtsTable.table_for(:map_cache), {map, MapData.new(map, 4, 4)})
        :ok = Cell.put(map, 1, 1, :wall, 1, blocks_movement: true)
      end

      assert :ok = Cell.clear_map("cleared")

      assert Cell.traversable?("cleared", 1, 1)
      refute Cell.traversable?("kept", 1, 1)

      for table <- [:dynamic_cell_source_index, :dynamic_cell_coordinate_index] do
        assert [_kept] = :ets.tab2list(EtsTable.table_for(table))
      end
    end

    test "the map flag overlay, keeping the agit row" do
      :ok = MapFlags.set_runtime("prontera", :gvg, true)
      :ok = MapFlags.set_runtime("izlude", :gvg, true)
      :ok = MapFlags.set_agit(true)

      assert :ok = MapFlags.clear_map("prontera")

      refute MapFlags.get("prontera", :gvg)
      assert MapFlags.get("izlude", :gvg)
      assert MapFlags.agit?()
    end

    test "pending movement of the map's own units, keeping a player's" do
      :ok = Movement.mark_dirty("prontera", :mob, 1, 1)
      :ok = Movement.mark_dirty("prontera", :player, 2, 1)
      :ok = Movement.mark_dirty("izlude", :mob, 3, 1)

      assert :ok = Movement.clear_map("prontera")

      keys = for {key, _state} <- :ets.tab2list(EtsTable.table_for(:movement_dirty)), do: key
      assert Enum.sort(keys) == [{"izlude", :mob, 3}, {"prontera", :player, 2}]
    end

    test "the rows of the castle on that map" do
      [cleared, kept | _rest] = CastleDb.all()
      :ok = CastleStore.init()

      for castle <- [cleared, kept], table <- [:castle_treasure, :castle_guardians] do
        :ets.insert(EtsTable.table_for(table), {{castle.id, 1}, 99})
      end

      assert :ok = CastleStore.clear_map(cleared.map)
      assert :ok = CastleStore.clear_map("prontera")

      for table <- [:castle_states, :castle_treasure, :castle_guardians] do
        ids =
          for row <- :ets.tab2list(EtsTable.table_for(table)) do
            case elem(row, 0) do
              {castle_id, _slot} -> castle_id
              castle_id -> castle_id
            end
          end

        refute cleared.id in ids
        assert kept.id in ids
      end
    end
  end

  test "clearing an NPC removes its flags, display and touch rows only" do
    [gid, other] = for _n <- 1..2, do: System.unique_integer([:positive])

    for id <- [gid, other] do
      :ets.insert(:npc_session_flags, {id, true, false, false})
      :ets.insert(:npc_display_overrides, {id, 100, "Name", 0})
      :ok = Touch.claim(id, 1)
    end

    on_exit(fn ->
      NpcSession.clear_npc(other)
      Touch.clear_npc(other)
    end)

    assert :ok = NpcSession.clear_npc(gid)
    assert :ok = Touch.clear_npc(gid)

    for table <- [:npc_session_flags, :npc_display_overrides, :npc_touching] do
      assert :ets.lookup(table, gid) == []
      assert [_row] = :ets.lookup(table, other)
    end
  end
end
