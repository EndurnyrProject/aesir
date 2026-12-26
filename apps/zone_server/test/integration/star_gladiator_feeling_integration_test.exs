defmodule Aesir.ZoneServer.Integration.StarGladiatorFeelingIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase

  import Aesir.Factory, only: [insert: 2]

  alias Aesir.Net.SkillCast
  alias Aesir.Net.SkillMenu
  alias Aesir.Net.SkillMenuReply
  alias Aesir.Net.StarGladiatorInfo
  alias Aesir.Repo

  test "Feeling pays on cast, cancel cannot save, and only the new offer can be confirmed" do
    character =
      insert(:character,
        class: 4047,
        base_level: 99,
        job_level: 50,
        int: 99,
        sp: 500,
        max_sp: 500,
        learned_skills: %{"427" => 3},
        last_map: "prontera"
      )

    session =
      start_player_session(character: character, map_name: "prontera", position: {150, 150})

    on_exit(fn -> end_player_session(session) end)
    flush_packets()
    sp = get_player_state(session.pid).stats.current_state.sp
    cast = %SkillCast{skill_id: 427, level: 1, target_id: character.id}
    simulate_incoming_message(session.pid, cast)

    assert_receive {:packet_sent, %SkillMenu{src_skill_id: 427, kind: :OPTIONS, entry_ids: [old]},
                    _},
                   5_000

    simulate_incoming_message(session.pid, %SkillMenuReply{src_skill_id: 427, cancel: true})
    assert_eventually(fn -> get_player_state(session.pid).stats.current_state.sp == sp - 100 end)
    simulate_incoming_message(session.pid, cast)
    assert_receive {:packet_sent, %SkillMenu{src_skill_id: 427, entry_ids: [current]}, _}, 5_000
    refute current == old
    simulate_incoming_message(session.pid, %SkillMenuReply{src_skill_id: 427, selected_id: old})

    simulate_incoming_message(session.pid, %SkillMenuReply{
      src_skill_id: 427,
      selected_id: current
    })

    assert_receive {:packet_sent,
                    %StarGladiatorInfo{
                      result: :SAVED,
                      slot: :SUN,
                      designation: {:map_name, "prontera"}
                    }, :gameplay},
                   1_000

    assert Repo.reload!(character).sg_feel_sun == "prontera"
    simulate_incoming_message(session.pid, cast)

    assert_receive {:packet_sent, %StarGladiatorInfo{result: :EXISTING, slot: :SUN}, :gameplay},
                   5_000

    assert get_player_state(session.pid).stats.current_state.sp == sp - 300
  end
end
