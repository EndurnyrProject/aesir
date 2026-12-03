defmodule Aesir.ZoneServer.Integration.TaekwonMissionIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase

  @moduletag :capture_log

  alias Aesir.Commons.Models.Character
  alias Aesir.Net.SkillCast
  alias Aesir.Net.SkillCastFailed
  alias Aesir.Net.TaekwonMissionInfo
  alias Aesir.Repo
  alias Aesir.ZoneServer.Mmo.MobManagement.SummonGroups
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonMission

  @taekwon 4046
  @poring 1002

  test "a cast over packets tells only its holder, is stored and is loaded again" do
    stub(SummonGroups, :pick_mission, fn :assignment -> @poring end)
    character = taekwon()
    holder = start_player_session(character: character, position: {150, 150})
    Mimic.allow(SummonGroups, self(), holder.pid)
    on_exit(fn -> if Process.alive?(holder.pid), do: end_player_session(holder) end)

    test_pid = self()
    connection = spawn_link(fn -> observer_connection(test_pid) end)

    observer =
      start_player_session(
        character: Aesir.Factory.insert(:character),
        connection_pid: connection,
        position: {151, 150}
      )

    on_exit(fn -> end_player_session(observer) end)
    flush_packets()

    simulate_incoming_message(holder.pid, %SkillCast{
      skill_id: 493,
      level: 1,
      target_id: character.id
    })

    assert_receive {:packet_sent, %TaekwonMissionInfo{mob_id: @poring, count: 0}, :gameplay},
                   2_000

    refute_receive {:observer_packet, %TaekwonMissionInfo{}}

    assert get_player_state(holder.pid).taekwon_mission == %TaekwonMission{mob_id: @poring}
    assert Repo.get!(Character, character.id).taekwon_mission_mob_id == @poring

    # A second cast keeps a target only when it has kills or loses the 1 in 100
    # roll; either way it is told before any failure.
    simulate_incoming_message(holder.pid, %SkillCast{
      skill_id: 493,
      level: 1,
      target_id: character.id
    })

    assert_receive {:packet_sent, %TaekwonMissionInfo{count: 0}, :gameplay}, 2_000

    GenServer.stop(holder.pid, :normal)
    restarted = start_player_session(character: Repo.get!(Character, character.id))
    on_exit(fn -> end_player_session(restarted) end)

    assert get_player_state(restarted.pid).taekwon_mission == %TaekwonMission{mob_id: @poring}
  end

  test "a held target with kills is kept, told and then failed" do
    character = taekwon(taekwon_mission_mob_id: @poring, taekwon_mission_count: 12)
    holder = start_player_session(character: character, position: {150, 150})
    on_exit(fn -> end_player_session(holder) end)
    flush_packets()

    simulate_incoming_message(holder.pid, %SkillCast{
      skill_id: 493,
      level: 1,
      target_id: character.id
    })

    assert_receive {:packet_sent, %TaekwonMissionInfo{mob_id: @poring, count: 12}, :gameplay},
                   2_000

    assert_receive {:packet_sent, %SkillCastFailed{skill_id: 493}, _channel}, 2_000
    assert get_player_state(holder.pid).stats.current_state.sp == 290
  end

  defp taekwon(attrs \\ []) do
    Aesir.Factory.insert(
      :character,
      Keyword.merge(
        [
          class: @taekwon,
          base_level: 50,
          job_level: 40,
          hp: 500,
          sp: 300,
          dex: 99,
          learned_skills: %{"493" => 1}
        ],
        attrs
      )
    )
  end

  defp observer_connection(test_pid) do
    receive do
      {:send, _channel, {_tag, packet}} ->
        send(test_pid, {:observer_packet, packet})
        observer_connection(test_pid)
    end
  end
end
