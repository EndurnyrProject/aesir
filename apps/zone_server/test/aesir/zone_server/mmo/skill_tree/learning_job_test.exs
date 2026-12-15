defmodule Aesir.ZoneServer.Mmo.SkillTree.LearningJobTest do
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.SkillTree.LearningJob
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression

  test "the earlier tree keeps the player's baby or rebirth variant, including mounted forms" do
    assert reached(:baby_knight2, 8) == :baby
    assert reached(:baby_knight2, 9) == :baby_swordman
    assert reached(:lord_knight, 8) == :novice_high
    assert reached(:lord_knight, 57) == :swordman_high
    assert reached(:lord_knight, 58) == :lord_knight
    assert reached(:super_novice, 9) == :super_novice
  end

  @tag game_mode: :renewal
  test "Summoners skip Novice but Super Novice expansions still reserve Super Novice points" do
    assert reached(:spirit_handler, 0) == :summoner
    assert reached(:super_novice_e, 9) == :super_novice
  end

  @tag game_mode: :renewal
  test "successive promotions reserve their actual levels and preserve the female transcendent branch" do
    archer = %PlayerProgression{job_id: id(:archer_high), job_level: 40}
    gypsy = promote(archer, :gypsy, 70)
    wanderer = promote(gypsy, :wanderer_t, 60)
    trouvere = promote(wanderer, :trouvere, 1)

    assert LearningJob.reached(trouvere, 47) == id(:archer_high)
    assert LearningJob.reached(trouvere, 48) == id(:gypsy)
    assert LearningJob.reached(trouvere, 116) == id(:gypsy)
    assert LearningJob.reached(trouvere, 117) == id(:wanderer_t)
    assert LearningJob.reached(trouvere, 175) == id(:wanderer_t)
    assert LearningJob.reached(trouvere, 176) == id(:trouvere)
  end

  defp promote(player, job, level) do
    levels = LearningJob.on_change(player, id(job))
    %{player | job_id: id(job), job_level: level, job_change_levels: levels}
  end

  defp reached(job, spent) do
    reached_id = LearningJob.reached(%PlayerProgression{job_id: id(job)}, spent)
    {:ok, name} = AvailableJobs.job_id_to_name(reached_id)
    name
  end

  defp id(job) do
    {:ok, id} = AvailableJobs.job_name_to_id(job)
    id
  end
end
