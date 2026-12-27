defmodule Aesir.ZoneServer.Unit.Mob.MvpCreditTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  import Mimic

  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Mmo.ItemDrop.LootOwnership
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Mob.MvpReward
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    stub(Config, :mvp_to_loot_priority?, fn -> false end)
    stub(Config, :first_attack_loot_bonus, fn -> 30 end)
    :ok
  end

  test "the same dealt-plus-tanked winner receives MVP credit and the tomb inscription" do
    hitter = player("Hitter")
    tank = player("Tank")
    other_map = player("Other Map", map_name: "geffen")
    offline = System.unique_integer([:positive]) + hitter + tank + other_map

    mob =
      boss(1000)
      |> MobState.add_typed_aggro({:player, hitter}, hitter, 100)
      |> MobState.add_typed_aggro({:player, tank}, tank, 40)
      |> MobState.record_tanked({:player, tank}, tank, 61)
      |> MobState.record_tanked({:player, other_map}, other_map, 1000)
      |> MobState.record_tanked({:player, offline}, offline, 1000)

    ownership = LootOwnership.determine_typed(mob)
    assert ownership.first == hitter

    assert {{^tank, "Tank", _, _}, "Tank"} = MvpReward.credit(mob, ownership, {:player, hitter})

    stub(Config, :mvp_to_loot_priority?, fn -> true end)
    assert {{^hitter, "Hitter", _, _}, "Hitter"} = MvpReward.credit(mob, ownership, nil)
  end

  test "ties keep the earliest entry and companion damage scores separately from its owner" do
    tank = player("Tank")
    owner = player("Owner")

    mob =
      boss(1000)
      |> MobState.record_tanked({:player, tank}, tank, 100)
      |> MobState.add_typed_aggro({:player, owner}, owner, 100)
      |> MobState.add_typed_aggro({:homunculus, 999}, owner, 80)

    assert {{^tank, "Tank", _, _}, "Tank"} = MvpReward.credit(mob, %LootOwnership{}, nil)

    mob = MobState.add_typed_aggro(mob, {:mob, 888}, owner, 1)
    assert {{^owner, "Owner", _, _}, "Owner"} = MvpReward.credit(mob, %LootOwnership{}, nil)
  end

  test "a boss without an MVP winner credits the loot owner before the direct killer" do
    looter = player("Looter")
    killer = player("Killer")
    mob = MobState.add_typed_aggro(boss(0), {:player, looter}, looter, 90)
    ownership = LootOwnership.determine_typed(mob)

    assert {nil, "Looter"} = MvpReward.credit(mob, ownership, {:player, killer})
    assert {nil, "Looter"} = MvpReward.credit(mob, ownership, nil)
    assert {nil, "Killer"} = MvpReward.credit(mob, %LootOwnership{}, {:player, killer})
    assert {nil, nil} = MvpReward.credit(mob, %LootOwnership{}, nil)
  end

  defp boss(mvp_exp) do
    definition = build(:mob_definition, mvp_exp: mvp_exp)
    mob = build(:mob_state, mob_data: definition)
    %{mob | spawn_ref: %{mob.spawn_ref | boss: true}}
  end

  defp player(name, opts \\ []) do
    player = build(:player_state, Keyword.put(opts, :character_name, name))
    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    player.character_id
  end
end
