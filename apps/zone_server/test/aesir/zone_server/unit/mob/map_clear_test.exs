defmodule Aesir.ZoneServer.Unit.Mob.MapClearTest do
  use ExUnit.Case, async: false
  use Mimic
  import Aesir.TestEtsSetup
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Mmo.MobManagement.Mobs
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn.SpawnArea
  alias Aesir.ZoneServer.Mmo.Woe.CastleDb
  alias Aesir.ZoneServer.Mmo.Woe.CastleStore
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  setup :set_mimic_from_context
  setup :setup_ets_tables

  test "only the registered castle units are protected, even among identical species" do
    stub(Broadcast, :to_in_range, fn _, _, _, _, _ -> :ok end)
    stub(Coordinator, :mob_died, fn _, _, _ -> :ok end)
    {:ok, mob} = Mobs.by_id(1288)
    castle = Enum.at(CastleDb.all(), 0)
    CastleStore.init(castle)
    CastleStore.set_emperium(castle.id, 1)
    :ets.insert(EtsTable.table_for(:castle_guardians), {{castle.id, 0}, 2})

    spawn = %MobSpawn{
      mob: mob.id,
      amount: 1,
      respawn_time: 5000,
      spawn_area: %SpawnArea{x: 100, y: 100}
    }

    state = MobState.new(1, mob, spawn, castle.map, 100, 100)
    request = {:combat, {:clear_on_map, castle.map, :suppress_rewards}}

    for id <- [1, 2] do
      protected = %{state | instance_id: id}
      assert {:reply, :protected, ^protected} = MobSession.handle_call(request, self(), protected)
    end

    assert {:reply, :skipped, _} =
             MobSession.handle_call(request, self(), %{state | map_name: "geffen"})

    assert {:reply, :killed, dead} =
             MobSession.handle_call(request, self(), %{state | instance_id: 3})

    assert dead.is_dead
    assert {:reply, :skipped, ^dead} = MobSession.handle_call(request, self(), dead)
  end
end
