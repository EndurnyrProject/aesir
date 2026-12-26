defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.DevilTest do
  use ExUnit.Case, async: true
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.JobManagement
  alias Aesir.ZoneServer.Mmo.Skill.Passives
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgDevil
  alias Aesir.ZoneServer.Unit.Player.StateCommit
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator

  setup :setup_ets_tables

  test "only the job cap unlocks Devil, at the same speed stage as other passives" do
    {:ok, job} = JobManagement.get_job_by_id(4047)
    below = player(job.max_job_level - 1, %{441 => 10})
    assert bonuses(below) == {0, 0}

    at_cap = player(job.max_job_level, %{441 => 10})
    expected = if GameMode.mode() == :renewal, do: {11, 0}, else: {0, 30}
    assert bonuses(at_cap) == expected

    ordinary = player(job.max_job_level, %{})
    assert at_cap.stats.combat_stats.hit == ordinary.stats.combat_stats.hit
    assert at_cap.stats.combat_stats.flee == ordinary.stats.combat_stats.flee
    boosted = put_in(at_cap.stats.modifiers.equipment[:aspd], 3)
    ordinary = put_in(ordinary.stats.modifiers.equipment[:aspd], 3)
    assert Calculator.calculate_aspd(boosted.stats) > Calculator.calculate_aspd(ordinary.stats)
  end

  test "learning, reaching the cap and reloading show the indicator; reset clears it" do
    {:ok, job} = JobManagement.get_job_by_id(4047)
    learned = player(job.max_job_level, %{441 => 1})
    id = learned.character_id
    below = put_in(learned.stats.progression.job_level, job.max_job_level - 1)
    reset = put_in(learned.stats.progression.learned_skills, %{})
    session = %{connection_pid: self(), game_state: below}
    active = StateCommit.commit(session, learned)
    assert_received {:send, _, {_, %Aesir.Net.StatusChange{efst: 152, unit_id: ^id, on: true}}}
    StateCommit.commit(active, learned)
    refute_received {:send, _, {_, %Aesir.Net.StatusChange{efst: 152}}}
    SgDevil.sync(self(), learned)
    assert_received {:send, _, {_, %Aesir.Net.StatusChange{efst: 152, on: true}}}
    cleared = StateCommit.commit(active, reset)
    assert_received {:send, _, {_, %Aesir.Net.StatusChange{efst: 152, on: false}}}
    StateCommit.commit(cleared, learned)
    assert_received {:send, _, {_, %Aesir.Net.StatusChange{efst: 152, on: true}}}
  end

  defp bonuses(%{stats: stats}), do: {Passives.aspd_bonus(stats), Passives.aspd_rate_bonus(stats)}

  defp player(job_level, skills) do
    player =
      build(:player_state,
        stats: %{
          base_stats: %{agi: 60, dex: 30},
          progression: %{
            job_id: 4047,
            job_level: job_level,
            base_level: 99,
            learned_skills: skills
          }
        }
      )

    %{player | stats: Calculator.calculate_stats(player.stats, player.character_id)}
  end
end
