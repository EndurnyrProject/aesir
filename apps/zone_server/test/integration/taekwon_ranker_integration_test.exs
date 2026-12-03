defmodule Aesir.ZoneServer.Integration.TaekwonRankerIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase

  @moduletag :capture_log

  alias Aesir.Commons.Models.Character
  alias Aesir.Net.MapLoaded
  alias Aesir.Net.SkillCast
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

    start_supervised!(TaekwonBoard)

    holder =
      start_player_session(character: character, position: {150, 150}, map_name: "prontera")

    on_exit(fn -> if Process.alive?(holder.pid), do: end_player_session(holder) end)

    # The login's first full calculation, at the map load, holds the tree.
    simulate_incoming_message(holder.pid, %MapLoaded{})

    assert_eventually(fn ->
      get_player_state(holder.pid).stats.ranker_skills[@tornado_stance] == 1
    end)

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

    # The stance is no longer held: a request for it is dropped, so it does not
    # toggle the stance off.
    sp = get_player_state(holder.pid).stats.current_state.sp
    cast(holder, character, @tornado_stance)
    assert get_player_state(holder.pid).stats.current_state.sp == sp
    assert StatusStorage.has_status?(:player, character.id, :sc_readystorm)

    stored = Repo.get!(Character, character.id)
    assert {stored.learned_skills, stored.skill_point} == {%{"1" => 9, "411" => 3}, 0}

    GenServer.stop(holder.pid, :normal)
    restarted = start_player_session(character: stored, map_name: "prontera")
    on_exit(fn -> end_player_session(restarted) end)
    simulate_incoming_message(restarted.pid, %MapLoaded{})
    assert_eventually(fn -> get_player_state(restarted.pid).pending_map_load == nil end)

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
