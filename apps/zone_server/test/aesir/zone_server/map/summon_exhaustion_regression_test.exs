defmodule Aesir.ZoneServer.Map.SummonExhaustionRegressionTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Unit.Mob.MobSupervisor

  setup :setup_ets_tables
  setup :set_mimic_from_context

  test "a selected follower cell must be within the map" do
    map = MapData.new("prontera", 40, 40)
    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", map})
    stub(MobSupervisor, :spawn_mob, fn _, _, _ -> {:ok, self()} end)
    state = build(:coordinator_state, map_data: map)

    assert {:reply, {:error, :no_walkable_cell}, ^state} =
             Coordinator.handle_call(
               {:summon_follower, 1002, 40, 5, 123},
               {self(), nil},
               state
             )
  end

  test "an exhausted search rejects coordinates outside the map" do
    map = MapData.new("prontera", 40, 40)
    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", map})

    for x <- 15..24, y <- 15..24 do
      :ok = Cell.put("prontera", x, y, :test_blocker, 1, blocks_movement: true)
    end

    stub(MobSupervisor, :spawn_mob, fn _, _, _ -> {:ok, self()} end)
    state = build(:coordinator_state, map_data: map)

    for {x, y} <- [{40, 5}, {5, 40}, {-1, 5}] do
      assert {:reply, {:error, _}, ^state} =
               Coordinator.handle_call({:summon_mob, 1002, x, y, []}, {self(), nil}, state)
    end
  end
end
