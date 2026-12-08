defmodule Aesir.ZoneServer.Mmo.Combat.TargetedPenaltyTest do
  use ExUnit.Case, async: true

  import Mimic
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Combat.DamageInputs
  alias Aesir.ZoneServer.Mmo.Combat.TargetedPenalty
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup {Aesir.TestEtsSetup, :setup_ets_tables}

  defp targeted_by(count), do: stub(UnitRegistry, :target_count, fn _ref -> count end)

  defp player(combat_stats) do
    target = build(:player_combatant, unit_id: 482)
    %{target | combat_stats: Map.merge(target.combat_stats, combat_stats)}
  end

  describe "flee/1" do
    test "each attacker from the third on takes 10 percent, truncated" do
      target = player(%{flee: 55})

      for {count, expected} <- [{0, 55}, {2, 55}, {3, 49}, {4, 44}, {7, 27}] do
        targeted_by(count)
        assert TargetedPenalty.flee(target) == expected
      end
    end

    test "a penalised FLEE never drops below 1, even past twelve attackers" do
      target = player(%{flee: 100})

      for count <- [12, 13, 255] do
        targeted_by(count)
        assert TargetedPenalty.flee(target) == 1
      end
    end

    test "a non-player target keeps its FLEE" do
      targeted_by(10)
      mob = build(:mob_combatant)
      assert TargetedPenalty.flee(mob) == mob.combat_stats.flee
    end
  end

  describe "defense/2" do
    test "each attacker from the third on takes 5 percent of both defenses" do
      target = player(%{})

      for {count, input, expected} <- [
            {2, {50, 40}, {50, 40}},
            {3, {50, 40}, {47, 38}},
            {7, {50, 40}, {37, 30}},
            {3, {-20, 40}, {-19, 38}}
          ] do
        targeted_by(count)
        assert TargetedPenalty.defense(target, input) == expected
      end
    end

    test "the count stops at 22 attackers and the soft DEF at 1" do
      targeted_by(30)
      assert TargetedPenalty.defense(player(%{}), {50, 40}) == {0, 1}
    end

    test "a player's soft DEF is at least 1 with no penalty" do
      targeted_by(0)
      assert TargetedPenalty.defense(player(%{}), {5, 0}) == {5, 1}
    end

    test "Steel Body keeps the hard DEF but not the soft DEF" do
      targeted_by(3)
      :ok = StatusStorage.apply_status(:player, 482, :sc_steelbody, val1: 1)
      assert TargetedPenalty.defense(player(%{}), {50, 40}) == {50, 38}
    end

    test "a non-player target keeps both defenses, unfloored" do
      targeted_by(10)
      assert TargetedPenalty.defense(build(:mob_combatant), {50, 0}) == {50, 0}
    end

    @tag game_mode: :renewal
    test "the penalty follows the attacker's equipment DEF-ignore" do
      targeted_by(3)
      attacker = build(:player_combatant, equip_modifiers: %{{:ignore_def_race, :all} => 10})
      target = player(%{def: 30, soft_def: 30})

      # 30 - 3 = 27, then 27 * 95 / 100 = 25. The reverse order would give 26.
      assert {25, 25} =
               DamageInputs.physical_defense(
                 target,
                 attacker,
                 :apply_status_def,
                 :apply_equipment_def_ignore
               )
    end
  end
end
