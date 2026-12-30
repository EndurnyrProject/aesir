defmodule Aesir.ZoneServer.Integration.StarGladiatorRewardsIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase
  import Aesir.Factory, only: [insert: 2]
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Unit.Mob.MobSession

  setup :set_mimic_from_context

  test "loot_leader_is_not_killer: the smaller contributor blesses both rewards" do
    stub(Config, :exp_bonus_attacker, fn -> 0 end)
    leader = insert(:character, base_level: 60, last_map: "prontera")

    killer =
      insert(:character,
        class: 4047,
        base_level: 60,
        job_level: 50,
        last_map: "prontera",
        sg_hate_sun: 1002,
        sg_hate_moon: 1002,
        learned_skills: %{"438" => 5, "439" => 5}
      )

    players =
      for character <- [leader, killer] do
        start_player_session(character: character, map_name: "prontera", position: {150, 150})
      end

    before = Enum.map(players, &experience/1)

    mob = start_mob_session(level: 60, max_hp: 100, position: {150, 151})
    :ok = MobSession.apply_damage(mob.pid, 80, leader.id)
    :ok = MobSession.apply_damage(mob.pid, 20, killer.id)
    assert get_mob_state(mob.pid).is_dead

    gained =
      for {player, {base, job}} <- Enum.zip(players, before) do
        {now_base, now_job} = experience(player)
        {now_base - base, now_job - job}
      end

    assert gained == [{12, 6}, {3, 1}]
  end

  defp experience(player) do
    %{base_exp: base, job_exp: job} = get_player_state(player.pid).stats.progression
    {base, job}
  end
end
