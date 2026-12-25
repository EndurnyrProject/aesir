defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlKainaTest do
  use ExUnit.Case, async: true

  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Skill.Passives
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator

  test "level seven adds 210 max SP without equipment or status rates" do
    stats = build(:player_stats, progression: %{job_id: 4049, base_level: 70, job_level: 1})
    trained = %{stats | progression: %{stats.progression | learned_skills: %{466 => 7}}}

    without_kaina = Calculator.calculate_stats(stats)
    with_kaina = Calculator.calculate_stats(trained)

    assert with_kaina.derived_stats.max_sp - without_kaina.derived_stats.max_sp == 210
  end

  test "equipment, item and status rates scale the flat SP bonuses" do
    stats =
      build(:player_stats,
        progression: %{job_id: 4049, base_level: 70, job_level: 1},
        modifiers: %{
          equipment: %{max_sp_rate: 10},
          passive: %{max_sp_rate: 0},
          status_effects: %{max_sp_item_rate: 10, max_sp_rate: 25}
        }
      )

    boosted = %{
      stats
      | granted_skills: %{466 => 7},
        modifiers: %{
          stats.modifiers
          | status_effects: Map.put(stats.modifiers.status_effects, :max_sp, 10)
        }
    }

    base = Calculator.calculate_derived_stats(stats)
    with_bonuses = Calculator.calculate_derived_stats(boosted)

    assert with_bonuses.derived_stats.max_sp - base.derived_stats.max_sp == 330
  end

  test "Happy Break at 500 max SP recovers 80 with Kaina and 40 without it" do
    resting =
      build(:player_state,
        action_state: :sitting,
        taekwon_rest: true,
        stats: %{derived_stats: %{max_sp: 500}, progression: %{learned_skills: %{423 => 10}}}
      )

    trained = put_in(resting.stats.progression.learned_skills[466], 7)

    assert %{sitting_sp_regen: 40} = Passives.sitting_regen(resting)
    assert %{sitting_sp_regen: 80} = Passives.sitting_regen(trained)
  end
end
