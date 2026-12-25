defmodule Aesir.ZoneServer.Unit.Mob.FullHealCreditTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  import Mimic

  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.Handlers.CombatHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  test "only Full Heal clears earlier loot and experience credit, even at full HP" do
    stub(Broadcast, :to_in_range, fn _, _, _, _, _ -> :ok end)
    stub(TargetResolver, :resolve_target_position, fn _ -> {:ok, :mob, {50, 50, "prontera"}} end)

    stub(UnitRegistry, :update_unit_state, fn :mob, 3001, state ->
      send(self(), {:published, state})
    end)

    target =
      build(:mob_state, instance_id: 3001, hp: 1, map_name: "prontera", x: 50, y: 50)
      |> MobState.add_aggro(1001, 50)
      |> MobState.add_typed_aggro({:player, 1001}, 1001, 50)

    amount = target.calculated.max_hp
    assert {:noreply, ordinary} = CombatHandler.handle_heal(amount, target)
    assert MobState.damage_log(ordinary) == [{1001, 50}]
    assert [%{reward_owner_id: 1001}] = MobState.typed_damage_log(ordinary)
    assert_received {:published, ^ordinary}

    for mob <- [target, ordinary] do
      assert {:noreply, healed} = CombatHandler.handle_heal(amount, mob, {0, 28})
      assert healed.hp == amount
      assert MobState.damage_log(healed) == []
      assert MobState.typed_damage_log(healed) == []
      assert_received {:published, ^healed}
    end
  end
end
