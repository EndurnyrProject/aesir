defmodule Aesir.ZoneServer.Integration.StarGladiatorHatredIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase

  import Aesir.Factory, only: [insert: 2]

  alias Aesir.Net.SkillCast
  alias Aesir.Net.SkillCastFailed
  alias Aesir.Net.SkillEffect
  alias Aesir.Net.StarGladiatorInfo
  alias Aesir.Repo

  test "an injured enemy's class survives login and another attempt pays even on refusal" do
    character =
      insert(:character,
        class: 4047,
        base_level: 99,
        job_level: 50,
        int: 99,
        sp: 500,
        max_sp: 500,
        learned_skills: %{"434" => 3},
        last_map: "prontera"
      )

    start = fn ->
      start_player_session(
        character: Repo.reload!(character),
        map_name: "prontera",
        position: {150, 150}
      )
    end

    mob =
      start_mob_session(unit_id: 9101, mob_id: 1002, position: {151, 150}, max_hp: 6000, hp: 100)

    on_exit(fn -> end_mob_session(mob) end)
    session = start.()
    flush_packets()
    sp = get_player_state(session.pid).stats.current_state.sp
    cast = %SkillCast{skill_id: 434, level: 2, target_id: mob.unit_id}
    simulate_incoming_message(session.pid, cast)
    assert_receive {:packet_sent, %SkillEffect{skill_id: 434, target_id: 9101}, _}, 5_000

    assert_receive {:packet_sent,
                    %StarGladiatorInfo{
                      result: :SAVED,
                      slot: :MOON,
                      designation: {:class_id, 1002}
                    }, :gameplay},
                   1_000

    simulate_incoming_message(session.pid, cast)
    assert_receive {:packet_sent, %SkillEffect{skill_id: 434}, _}, 5_000

    assert_receive {:packet_sent,
                    %StarGladiatorInfo{result: :EXISTING, designation: {:class_id, 1002}},
                    :gameplay},
                   1_000

    assert_receive {:packet_sent, %SkillCastFailed{skill_id: 434}, _}, 1_000
    assert get_player_state(session.pid).stats.current_state.sp == sp - 200
    end_player_session(session)
    reconnected = start.()
    on_exit(fn -> end_player_session(reconnected) end)
    assert get_player_state(reconnected.pid).star_gladiator.hate_moon == 1002
  end
end
