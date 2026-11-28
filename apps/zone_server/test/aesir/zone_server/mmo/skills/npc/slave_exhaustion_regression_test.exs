defmodule Aesir.ZoneServer.Mmo.Skills.Npc.SlaveExhaustionRegressionTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.MobManagement.Mobs
  alias Aesir.ZoneServer.Mmo.Skills.Npc.SlaveSummon
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Mob.MobSupervisor

  setup :setup_ets_tables
  setup :set_mimic_from_context

  test "a follower remains on its master when its nearby search is exhausted" do
    map = MapData.new("prontera", 40, 40)
    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", map})
    state = build(:coordinator_state, map_data: map)
    {:ok, data} = Mobs.by_id(1002)
    caster = struct(MobState, instance_id: 123, mob_data: data, map_name: "prontera", x: 0, y: 10)
    test_pid = self()

    stub(MobSupervisor, :spawn_mob, fn _, mob, _ ->
      send(test_pid, {:spawned, mob.x, mob.y})
      {:ok, self()}
    end)

    stub(Coordinator, :summon_follower, fn _, id, x, y, master_id ->
      {:reply, result, _} =
        Coordinator.handle_call({:summon_follower, id, x, y, master_id}, {self(), nil}, state)

      result
    end)

    assert {:ok, _} = SlaveSummon.summon(caster, 1, %{condition: %{val1: 1002}})
    assert_received {:spawned, 0, 10}
  end
end
