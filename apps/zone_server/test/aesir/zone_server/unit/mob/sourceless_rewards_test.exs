defmodule Aesir.ZoneServer.Unit.Mob.SourcelessRewardsTest do
  use ExUnit.Case, async: false
  use Mimic
  import Aesir.TestEtsSetup
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Mmo.ItemDrop.LootOwnership
  alias Aesir.ZoneServer.Mmo.MobManagement.MobDrop
  alias Aesir.ZoneServer.Mmo.MobManagement.Mobs
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn.SpawnArea
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState

  setup :set_mimic_from_context
  setup :setup_ets_tables

  test "an untouched monster drops its table with no pickup priority" do
    stub(Broadcast, :to_in_range, fn _, _, _, _, _ -> :ok end)
    stub(Coordinator, :mob_died, fn _, _, _ -> :ok end)

    stub(Coordinator, :drop_items, fn _, items, _, _, opts ->
      send(self(), {:floor, items, opts})
      :ok
    end)

    {:ok, mob} = Mobs.by_id(1002)

    spawn = %MobSpawn{
      mob: 1002,
      amount: 1,
      respawn_time: 5000,
      spawn_area: %SpawnArea{x: 100, y: 100}
    }

    state =
      MobState.new(
        1,
        %{mob | drops: [%MobDrop{item: "Red_Potion", rate: 10_000}]},
        spawn,
        "prontera",
        100,
        100
      )

    {:noreply, _} = MobSession.handle_cast({:combat, {:apply_damage, 100_000, nil}}, state)
    assert_received {:floor, [item], [ownership: {%LootOwnership{first: nil}, false}]}
    assert elem(item, 0) == 501
    refute_received {:loot, _}
  end
end
