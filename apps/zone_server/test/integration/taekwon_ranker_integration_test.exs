defmodule Aesir.ZoneServer.Integration.TaekwonRankerIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase

  @moduletag :capture_log

  alias Aesir.Commons.Models.Character
  alias Aesir.Net.SkillCast
  alias Aesir.Net.SkillCastFailed
  alias Aesir.Net.SkillList
  alias Aesir.Repo
  alias Aesir.ZoneServer.Mmo.Fame.Store
  alias Aesir.ZoneServer.Mmo.Fame.TaekwonBoard
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerSession

  @taekwon 4046
  @running 411
  @tornado_stance 412

  test "eviction restores earned levels only at the skill-tree recalculation boundary" do
    start_supervised!(TaekwonBoard)

    character =
      Aesir.Factory.insert(:character,
        class: @taekwon,
        base_level: 90,
        job_level: 50,
        hp: 500,
        sp: 300,
        fame: 5,
        skill_point: 0,
        learned_skills: %{"1" => 9, "411" => 3}
      )

    holder = start_player_session(character: character, position: {150, 150})
    on_exit(fn -> if Process.alive?(holder.pid), do: end_player_session(holder) end)
    assert get_player_state(holder.pid).stats.ranker_skills[@tornado_stance] == 1
    flush_packets()

    # A held skill casts; a ranker's skill reset changes nothing.
    cast(holder, character, @tornado_stance)

    assert_eventually(fn ->
      StatusStorage.has_status?(:player, character.id, :sc_readystorm)
    end)

    send(holder.pid, {:progression, {:reset_skills}})
    assert get_player_state(holder.pid).stats.progression.learned_skills == %{1 => 9, 411 => 3}

    # The board drops the player; the held levels stay until a recalculation.
    :ok = Store.persist(character.id, 0)
    :ok = TaekwonBoard.invalidate()
    assert_eventually(fn -> not TaekwonBoard.member?(character.id) end)
    assert get_player_state(holder.pid).stats.ranker_skills[@tornado_stance] == 1
    flush_packets()

    PlayerSession.recalculate_stats(holder.pid)

    assert_receive {:packet_sent, %SkillList{skills: skills}, _channel}, 2_000
    levels = Map.new(skills, &{&1.skill_id, &1.level})
    assert {levels[@running], levels[@tornado_stance]} == {3, 0}
    assert get_player_state(holder.pid).stats.ranker_skills == %{}

    cast(holder, character, @tornado_stance)
    assert_receive {:packet_sent, %SkillCastFailed{skill_id: @tornado_stance}, _channel}, 2_000

    stored = Repo.get!(Character, character.id)
    assert {stored.learned_skills, stored.skill_point} == {%{"1" => 9, "411" => 3}, 0}

    GenServer.stop(holder.pid, :normal)
    restarted = start_player_session(character: stored)
    on_exit(fn -> end_player_session(restarted) end)

    %{stats: stats} = get_player_state(restarted.pid)
    assert {stats.ranker_skills, stats.progression.learned_skills} == {%{}, %{1 => 9, 411 => 3}}
  end

  defp cast(holder, character, skill_id) do
    simulate_incoming_message(holder.pid, %SkillCast{
      skill_id: skill_id,
      level: 1,
      target_id: character.id
    })
  end
end
