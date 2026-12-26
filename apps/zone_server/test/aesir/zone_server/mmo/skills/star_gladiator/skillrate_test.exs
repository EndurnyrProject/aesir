defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.SkillrateTest do
  use ExUnit.Case, async: true
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  alias Aesir.ZoneServer.Mmo.Skill.Passives
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.SkillrateUp
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  setup do
    player =
      build(:player_state,
        stats: %{combat_stats: %CombatStats{}, progression: %{learned_skills: %{263 => 5}}}
      )

    UnitRegistry.register_player(player, self())
    %{player: player, id: player.character_id}
  end

  test "an increase belongs to one skill and one roll", %{id: id} do
    for {level, classic, renewal, counter} <- [{1, 50, 60, 40}, {2, 62, 75, 50}, {3, 75, 90, 60}] do
      for {base, expected} <- [{25, classic}, {30, renewal}] do
        SkillrateUp.grant(id, :triple, level)
        assert SkillrateUp.consume(id, 419, 20) == 20
        assert SkillrateUp.consume(id, 263, base) == expected
        assert SkillrateUp.consume(id, 263, base) == base
      end

      SkillrateUp.grant(id, :counter, level)
      assert SkillrateUp.consume(id, 419, 20) == counter
    end
  end

  test "a missed replacement spends the roll and an expired entry cannot raise the rate", %{
    player: player,
    id: id
  } do
    SkillrateUp.grant(id, :triple, 1)
    entry = StatusStorage.get_status(:player, id, :sc_skillrate_up)
    assert entry.expires_at - entry.started_at == 10_000

    seed =
      Enum.find(1..100, fn n ->
        :rand.seed(:exsss, {n, 2, 3})
        :rand.uniform(100) > 60
      end)

    :rand.seed(:exsss, {seed, 2, 3})
    assert :normal == Passives.attack_replacement(player)
    refute StatusStorage.has_status?(:player, id, :sc_skillrate_up)
    StatusStorage.apply_status(:player, id, :sc_skillrate_up, val1: 263, val2: 200, duration: 1)

    StatusStorage.update_status(
      :player,
      id,
      :sc_skillrate_up,
      &%{&1 | expires_at: System.monotonic_time(:millisecond) - 1}
    )

    assert SkillrateUp.consume(id, 263, 25) == 25
  end
end
