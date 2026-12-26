defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.AngerTest do
  use ExUnit.Case, async: true
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.MagicDamageCalculator
  alias Aesir.ZoneServer.Mmo.Mechanics.PhysicalAttack.PreRenewal
  alias Aesir.ZoneServer.Mmo.Mechanics.PhysicalAttack.Renewal
  alias Aesir.ZoneServer.Mmo.Skill.StarGladiator
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.Anger
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  test "the first match selects the skill even if unlearned, Miracle forces Star" do
    target = build(:mob_combatant, monster_id: 1002)
    player = attacker(%{435 => 3, 436 => 2, 437 => 1})
    assert Anger.rate(player, target) == if(GameMode.mode() == :renewal, do: 75, else: 90)
    assert Anger.rate(attacker(%{436 => 2}), target) == 0
    assert Anger.rate(player, %{target | monster_id: 1003}) == 0
    StatusStorage.apply_status(:player, player.unit_id, :sc_miracle, duration: 60_000)
    assert Anger.rate(player, target) == if(GameMode.mode() == :renewal, do: 25, else: 34)
  end

  test "both hands truncate each of four components separately in renewal, the skilled base in classic" do
    context = %{
      skill_id: 5,
      skill_ratio: 150,
      anger_rate: 10,
      size_rate: 100,
      attacker_cards: [],
      defense_mode: :ignore
    }

    for hand <- [:right_hand, :left_hand] do
      parts = %{
        source: :weapon,
        hand: hand,
        status_atk: 11,
        weapon_atk: 19,
        flat_atk: 9,
        mastery_atk: 15,
        percent_atk: 10,
        refine_atk: 0,
        overrefine_atk: 0
      }

      assert Renewal.calculate_components(parts, context) == 100

      assert PreRenewal.before_defense(
               %{parts | status_atk: 0, weapon_atk: 33, flat_atk: 0},
               context
             ) == 53
    end
  end

  test "only matching weapon hits gain damage, not spells" do
    target = build(:mob_combatant, monster_id: 1002)
    target = %{target | combat_stats: %{target.combat_stats | mdef: 0, soft_mdef: 0}}
    trained = attacker(%{435 => 3})

    player = %{
      build(:player_combatant)
      | anger: trained.anger,
        base_stats: trained.base_stats,
        progression: trained.progression
    }

    player = %{
      player
      | combat_stats: %{player.combat_stats | matk: 100, matk_min: 100, matk_max: 100}
    }

    ordinary = %{player | anger: nil}

    for opts <- [[], [skill_id: 5, skill_ratio: 150]] do
      assert damage(player, target, opts) > damage(ordinary, target, opts)
      assert damage(player, %{target | monster_id: 1003}, opts) == damage(ordinary, target, opts)
    end

    assert damage(player, target, :magic) == damage(ordinary, target, :magic)
  end

  defp damage(player, target, opts) do
    :rand.seed(:exsss, {7, 7, 7})

    {:ok, result} =
      case opts do
        :magic -> MagicDamageCalculator.calculate_magic_damage(player, target, element: :fire)
        _ -> DamageCalculator.calculate_damage(player, target, [skip_crit: true] ++ opts)
      end

    result.damage
  end

  defp attacker(skills) do
    build(:player_state,
      star_gladiator: %StarGladiator{hate_sun: 1002, hate_moon: 1002},
      stats: %{
        combat_stats: %CombatStats{},
        progression: %{base_level: 99, learned_skills: skills},
        base_stats: %{str: 41, dex: 90, luk: 81}
      }
    )
    |> tap(&UnitRegistry.register_player(&1, self()))
    |> PlayerState.to_combatant()
  end
end
