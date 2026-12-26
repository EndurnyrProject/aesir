defmodule Aesir.ZoneServer.Integration.StarGladiatorRewardsIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase
  import Aesir.Factory, only: [insert: 2]
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Phoenix.PubSub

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

    for character <- [leader, killer] do
      start_player_session(character: character, map_name: "prontera", position: {150, 150})
      PubSub.subscribe(Aesir.PubSub, "player:#{character.id}")
    end

    mob = start_mob_session(level: 60, max_hp: 100, position: {150, 151})
    :ok = MobSession.apply_damage(mob.pid, 80, leader.id)
    :ok = MobSession.apply_damage(mob.pid, 20, killer.id)
    assert get_mob_state(mob.pid).is_dead
    assert_receive {:progression, {:mob_kill_exp, 12, 6, :formless, :normal}}
    assert_receive {:progression, {:mob_kill_exp, 3, 1, :formless, :normal}}
  end
end
