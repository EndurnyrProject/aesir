defmodule Aesir.ZoneServer.Integration.SourcelessRewardsIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase
  alias Aesir.Net.ItemOnGround
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Mmo.MobManagement.MobDrop
  alias Aesir.ZoneServer.Mmo.MobManagement.Mobs
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.UnitRegistry

  test "an observer sees the newly edited guaranteed drop without a killer" do
    observer =
      start_player_session(
        id: 6182,
        name: "Observer",
        map_name: "prontera",
        position: {150, 150},
        connection_pid: self()
      )

    on_exit(fn -> end_player_session(observer) end)
    {:ok, id} = Coordinator.summon_mob("prontera", 1002, 150, 150)
    {:ok, {_, _, pid}} = UnitRegistry.get_unit(:mob, id)
    on_exit(&Mobs.reload/0)
    Mobs.put_drops(1002, [%MobDrop{item: "Red_Potion", rate: 10_000}])
    MobSession.apply_damage(pid, 100_000, nil)
    assert_receive {:send, _, {_, %ItemOnGround{nameid: 501}}}, 2000
  end
end
