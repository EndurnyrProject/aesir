defmodule Aesir.ZoneServer.Integration.GmMapClearIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase
  alias Aesir.ZoneServer.Gm.Commands.KillMonster2
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Unit.UnitRegistry

  test "clear targets only the named map" do
    start_per_test_map("geffen")
    {:ok, local} = Coordinator.summon_mob("prontera", 1002, 150, 150)
    {:ok, other} = Coordinator.summon_mob("geffen", 1002, 120, 100)
    :ok = KillMonster2.execute(["geffen.gat"], %{game_state: %{map_name: "prontera"}})

    assert_receive {:send, :world,
                    {:chat_notice, %{kind: :INFO, text: "geffen: killed: 1," <> _}}},
                   3000

    assert {:ok, _} = UnitRegistry.get_unit(:mob, local)
    refute match?({:ok, _}, UnitRegistry.get_unit(:mob, other))
  end
end
