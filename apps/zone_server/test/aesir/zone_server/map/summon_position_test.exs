defmodule Aesir.ZoneServer.Map.SummonPositionTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Mob.MobSupervisor
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :set_mimic_from_context

  test "a negative coordinate searches near the source" do
    map = MapData.new("prontera", 40, 40)
    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", map})
    stub(MobSupervisor, :spawn_mob, fn _, %MobState{}, _ -> {:ok, self()} end)
    state = build(:coordinator_state, map_data: map)

    assert {:reply, {:ok, id}, _} =
             Coordinator.handle_call(
               {:summon_mob, 1002, -1, 5, [source_position: {20, 20}]},
               {self(), nil},
               state
             )

    assert {:ok, {MobState, mob, _}} = UnitRegistry.get_unit(:mob, id)
    assert mob.x in 19..21 and mob.y in 19..21
    assert Cell.traversable?("prontera", mob.x, mob.y)
  end

  test "a cross-map source searches on the source map" do
    source = MapData.new("source", 40, 40)
    target = MapData.new("target", 40, 40)
    :ets.insert(EtsTable.table_for(:map_cache), [{"source", source}, {"target", target}])

    for x <- 19..21, y <- 19..21 do
      :ok = Cell.put("target", x, y, :test_blocker, 1, blocks_movement: true)
    end

    stub(MobSupervisor, :spawn_mob, fn _, %MobState{}, _ -> {:ok, self()} end)
    state = build(:coordinator_state, map_data: target)

    assert {:reply, {:ok, id}, _} =
             Coordinator.handle_call(
               {:summon_mob, 1002, -1, 5, [source_position: {20, 20}, source_map: "source"]},
               {self(), nil},
               state
             )

    assert {:ok, {MobState, mob, _}} = UnitRegistry.get_unit(:mob, id)
    assert mob.x in 19..21 and mob.y in 19..21
    assert {mob.x, mob.y} != {20, 20}
    assert Cell.dynamically_blocked?("target", mob.x, mob.y)
  end

  test "border and source-free negative coordinates search the map interior" do
    map = MapData.new("prontera", 40, 40)
    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", map})
    stub(MobSupervisor, :spawn_mob, fn _, %MobState{}, _ -> {:ok, self()} end)
    state = build(:coordinator_state, map_data: map)

    for {x, y} <- [{0, 5}, {40, 5}, {5, 40}, {-1, 5}] do
      assert {:reply, {:ok, id}, _} =
               Coordinator.handle_call({:summon_mob, 1002, x, y, []}, {self(), nil}, state)

      assert {:ok, {MobState, mob, _}} = UnitRegistry.get_unit(:mob, id)
      assert mob.x in 15..24 and mob.y in 15..24
      assert Cell.traversable?("prontera", mob.x, mob.y)
    end
  end

  test "an exhausted map-wide search retains the supplied coordinates" do
    map = MapData.new("prontera", 40, 40)
    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", map})

    for x <- 15..24, y <- 15..24 do
      :ok = Cell.put("prontera", x, y, :test_blocker, 1, blocks_movement: true)
    end

    stub(MobSupervisor, :spawn_mob, fn _, %MobState{}, _ -> {:ok, self()} end)
    state = build(:coordinator_state, map_data: map)

    assert {:reply, {:ok, id}, _} =
             Coordinator.handle_call({:summon_mob, 1002, 0, 5, []}, {self(), nil}, state)

    assert {:ok, {MobState, mob, _}} = UnitRegistry.get_unit(:mob, id)
    assert {mob.x, mob.y} == {0, 5}
  end

  test "an in-bounds blocked summon cell is retained" do
    map = MapData.new("prontera", 40, 40)
    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", map})
    :ok = Cell.put("prontera", 20, 20, :test_blocker, 1, blocks_movement: true)
    stub(MobSupervisor, :spawn_mob, fn _, %MobState{}, _ -> {:ok, self()} end)
    state = build(:coordinator_state, map_data: map)

    assert {:reply, {:ok, id}, _} =
             Coordinator.handle_call({:summon_mob, 1002, 20, 20, []}, {self(), nil}, state)

    assert {:ok, {MobState, mob, _}} = UnitRegistry.get_unit(:mob, id)
    assert {mob.x, mob.y} == {20, 20}
  end
end
