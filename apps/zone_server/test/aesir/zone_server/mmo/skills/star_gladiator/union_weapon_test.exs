defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.UnionWeaponTest do
  use ExUnit.Case, async: true
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.UnitRegistry
  setup :setup_ets_tables

  test "Union bypasses flee but not perfect dodge or critical selection" do
    attacker = %{hit: 1, char_id: 17, unit_type: :player}
    target = %{flee: 999, perfect_dodge: 0, unit_id: 7}
    :rand.seed(:exsss, {6, 7, 8})
    assert :miss = HitCalculations.calculate_hit_result(attacker, target)
    StatusStorage.apply_status(:player, 17, :sc_fusion, val1: 1)
    :rand.seed(:exsss, {6, 7, 8})
    assert :hit = HitCalculations.calculate_hit_result(attacker, target)

    assert :critical =
             HitCalculations.calculate_hit_result(
               Map.put(attacker, :critical, fn -> true end),
               target
             )

    assert :perfect_dodge =
             HitCalculations.calculate_hit_result(attacker, %{target | perfect_dodge: 1000})
  end

  test "normal and skill damage skip hard and soft defense" do
    player = build(:player_combatant)

    UnitRegistry.register_player(
      build(:player_state,
        character_id: player.unit_id,
        stats: %{combat_stats: player.combat_stats}
      ),
      self()
    )

    mob = build(:mob_combatant)
    armored = %{mob | combat_stats: %{mob.combat_stats | def: 80, soft_def: 37}}
    bare = %{mob | combat_stats: %{mob.combat_stats | def: 0, soft_def: 0}}

    for opts <- [[], [skill_id: 5, skill_ratio: 150]] do
      StatusStorage.remove_status(:player, player.unit_id, :sc_fusion)
      expected = damage(player, bare, opts)
      assert damage(player, armored, opts) < expected
      StatusStorage.apply_status(:player, player.unit_id, :sc_fusion, val1: 1)
      assert damage(player, armored, opts) == expected
    end
  end

  defp damage(player, mob, opts) do
    :rand.seed(:exsss, {7, 7, 7})
    {:ok, result} = DamageCalculator.calculate_damage(player, mob, [skip_crit: true] ++ opts)
    result.damage
  end
end
