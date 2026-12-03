defmodule Aesir.ZoneServer.Integration.TaekwonMissionIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase

  @moduletag :capture_log

  alias Aesir.Commons.Models.Character
  alias Aesir.Net.FameUpdate
  alias Aesir.Net.SkillCast
  alias Aesir.Net.SkillCastFailed
  alias Aesir.Net.TaekwonMissionInfo
  alias Aesir.Repo
  alias Aesir.ZoneServer.Mmo.Fame.TaekwonBoard
  alias Aesir.ZoneServer.Mmo.MobManagement.SummonGroups
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonMission
  alias Aesir.ZoneServer.Unit.Mob.MobSession

  @taekwon 4046
  @poring 1002
  @lunatic 1063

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
    before_sp = get_player_state(holder.pid).stats.current_state.sp

    simulate_incoming_message(holder.pid, %SkillCast{
      skill_id: 493,
      level: 1,
      target_id: character.id
    })

    assert_receive {:packet_sent, %TaekwonMissionInfo{mob_id: @poring, count: 12}, :gameplay},
                   2_000

    assert_receive {:packet_sent, %SkillCastFailed{skill_id: 493}, _channel}, 2_000
    assert get_player_state(holder.pid).stats.current_state.sp == before_sp - 10
  end

  test "final kills count silently, then complete with fame, a stored replacement and a board entry" do
    stub(SummonGroups, :pick_mission, fn {:replacement, 50} -> @lunatic end)
    start_supervised!(TaekwonBoard)
    character = taekwon(taekwon_mission_mob_id: @poring, taekwon_mission_count: 98)
    holder = start_player_session(character: character, position: {150, 150})
    Mimic.allow(SummonGroups, self(), holder.pid)
    on_exit(fn -> if Process.alive?(holder.pid), do: end_player_session(holder) end)
    refute TaekwonBoard.member?(character.id)
    flush_packets()

    kill_poring(character)

    assert_eventually(fn -> get_player_state(holder.pid).taekwon_mission.count == 99 end)
    assert Repo.get!(Character, character.id).taekwon_mission_count == 99
    refute_received {:packet_sent, %TaekwonMissionInfo{}, _channel}
    refute_received {:packet_sent, %FameUpdate{}, _channel}

    kill_poring(character)

    assert %FameUpdate{category: :RANKING_TAEKWON, awarded_points: 1, total_fame: 1} =
             next_mission_packet()

    assert %TaekwonMissionInfo{mob_id: @lunatic, count: 0} = next_mission_packet()

    assert %Character{taekwon_mission_mob_id: @lunatic, taekwon_mission_count: 0, fame: 1} =
             Repo.get!(Character, character.id)

    assert_eventually(fn -> TaekwonBoard.member?(character.id) end)

    GenServer.stop(holder.pid, :normal)
    restarted = start_player_session(character: Repo.get!(Character, character.id))
    on_exit(fn -> end_player_session(restarted) end)

    assert %{taekwon_mission: %TaekwonMission{mob_id: @lunatic, count: 0}, fame: 1} =
             get_player_state(restarted.pid)
  end

  defp kill_poring(character) do
    mob = start_mob_session(mob_id: @poring, max_hp: 10, position: {152, 150})
    MobSession.apply_damage(mob.pid, 1_000, character.id)
  end

  # The next Mission or fame packet the holder receives.
  defp next_mission_packet do
    receive do
      {:packet_sent, %kind{} = packet, :gameplay} when kind in [FameUpdate, TaekwonMissionInfo] ->
        packet
    after
      2_000 -> flunk("no Mission or fame packet")
    end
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
