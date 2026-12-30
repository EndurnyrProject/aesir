defmodule Aesir.ZoneServer.Integration.StarGladiatorJourneyIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase

  import Aesir.Factory, only: [insert: 2]

  alias Aesir.Net.ActionRequest
  alias Aesir.Net.DoridoriRequest
  alias Aesir.Net.LearnSkill
  alias Aesir.Net.SkillCast
  alias Aesir.Net.SkillCastFailed
  alias Aesir.Net.SkillMenu
  alias Aesir.Net.SkillMenuReply
  alias Aesir.Net.StarGladiatorInfo
  alias Aesir.Net.StatusChange
  alias Aesir.Repo
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Mmo.Combat.AutoAttack
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Efst
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Miracle
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.Stats

  setup :set_mimic_from_context

  @tag natural_regen: true
  test "the alternate appearance learns through prerequisites and keeps private choices across login" do
    stub(Config, :allow_skill_without_day?, fn -> true end)
    stub(Config, :sg_angel_skill_ratio, fn -> 10_000 end)
    stub(Config, :sg_miracle_skill_ratio, fn -> 0 end)
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)
    character = gladiator(4048)
    id = character.id
    session = login(character)
    neighbor = watch_nearby()
    learn(session.pid)
    mob = start_mob_session(level: 90, position: {151, 150}, max_hp: 6000, hp: 1)
    designate(session.pid, id, mob.unit_id)
    end_player_session(session)

    next = login(Repo.reload!(character))
    p = get_player_state(next.pid)
    assert Stats.skill_level(p.stats, 411) == 10
    assert Stats.skill_level(p.stats, 444) == 1
    assert p.star_gladiator.feel_moon == "prontera"
    assert p.star_gladiator.hate_moon == 1002
    assert StatusStorage.has_status?(:player, id, :sc_knowledge)
    simulate_incoming_message(next.pid, %SkillCast{skill_id: 432, level: 1, target_id: id})
    assert_eventually(fn -> StatusStorage.has_status?(:player, id, :sc_moon_comfort) end)
    attacker = get_player_state(next.pid)
    AutoAttack.execute_attack(attacker.stats, attacker, {:mob, mob.unit_id})
    assert_experience_gained(next.pid, attacker, {15, 7})
    reset_and_retry(next, neighbor, character)
    refute_received :leaked_designation
  end

  test "a map change ends Miracle but leaves a real Spirit intact" do
    start_per_test_map("izlude")
    c = gladiator(4047)
    session = login(c)
    Miracle.attempt(c.id, fn _ -> 1 end)
    assert Miracle.active?(c.id)
    refute StatusStorage.has_status?(:player, c.id, :sc_spirit)

    Interpreter.apply_status(:player, c.id, :sc_spirit,
      val1: 1,
      val2: SoulLink.skill_id(:star_gladiator),
      duration: 60_000,
      caster_id: c.id,
      source_type: :player
    )

    assert StatusStorage.has_status?(:player, c.id, :sc_spirit)
    PlayerSession.warp(session.pid, "izlude", 100, 100)
    assert_eventually(fn -> get_player_state(session.pid).map_name == "izlude" end)
    refute Miracle.active?(c.id)
    assert StatusStorage.has_status?(:player, c.id, :sc_spirit)
  end

  defp reset_and_retry(session, neighbor, character) do
    for player <- [session, neighbor],
        do: simulate_incoming_message(player.pid, %ActionRequest{action: 2})

    assert eventually(fn -> get_player_state(session.pid).taekwon_rest end)

    :sys.replace_state(session.pid, fn state ->
      %{state | regen_timing: %{state.regen_timing | skill_sp_acc: 0}}
    end)

    simulate_incoming_message(session.pid, %DoridoriRequest{})
    assert eventually(fn -> :sys.get_state(session.pid).regen_timing.doridori end)

    :sys.replace_state(session.pid, fn state ->
      %{state | regen_timing: %{state.regen_timing | skill_sp_acc: 9999}}
    end)

    assert_receive {:packet_sent, %StarGladiatorInfo{result: :RESET}, :gameplay}, 2_000
    end_player_session(session)

    fresh = login(Repo.reload!(character))

    simulate_incoming_message(fresh.pid, %SkillCast{
      skill_id: 432,
      level: 1,
      target_id: character.id
    })

    assert_receive {:packet_sent, %SkillCastFailed{skill_id: 432}, _}, 1000
    refute StatusStorage.has_status?(:player, character.id, :sc_moon_comfort)
    target = start_mob_session(level: 90, position: {151, 150}, max_hp: 6000, hp: 1)
    p = get_player_state(fresh.pid)
    AutoAttack.execute_attack(p.stats, p, {:mob, target.unit_id})
    assert_experience_gained(fresh.pid, p, {10, 5})
  end

  defp assert_experience_gained(pid, %{stats: %{progression: before}}, gained) do
    assert_eventually(fn ->
      now = get_player_state(pid).stats.progression
      {now.base_exp - before.base_exp, now.job_exp - before.job_exp} == gained
    end)
  end

  defp gladiator(job) do
    insert(:character,
      class: job,
      base_level: 90,
      job_level: 50,
      skill_point: 30,
      int: 99,
      str: 80,
      sp: 500,
      max_sp: 500,
      last_map: "prontera",
      learned_skills: %{
        "1" => 9,
        "411" => 10,
        "422" => 10,
        "423" => 10,
        "424" => 5,
        "425" => 7,
        "419" => 7
      }
    )
  end

  defp login(character),
    do: start_player_session(character: character, map_name: "prontera", position: {150, 150})

  defp learn(pid) do
    for skill <-
          [427, 427, 434, 434, 432, 436, 441] ++
            List.duplicate(439, 5) ++ List.duplicate(443, 8) ++ [444] do
      simulate_incoming_message(pid, %LearnSkill{skill_id: skill})
    end

    devil = Efst.id(:devil1)
    assert_receive {:packet_sent, %StatusChange{efst: ^devil, on: true}, _}, 2000
    stats = get_player_state(pid).stats
    assert Stats.skill_level(stats, 443) == 8
    assert Stats.skill_level(stats, 444) == 0
    for skill <- [443, 444], do: simulate_incoming_message(pid, %LearnSkill{skill_id: skill})
    assert Stats.skill_level(get_player_state(pid).stats, 444) == 1
  end

  defp designate(pid, id, target) do
    simulate_incoming_message(pid, %SkillCast{skill_id: 427, level: 2, target_id: id})
    assert_receive {:packet_sent, %SkillMenu{src_skill_id: 427, entry_ids: [offer]}, _}, 5000
    simulate_incoming_message(pid, %SkillMenuReply{src_skill_id: 427, selected_id: offer})

    assert_receive {:packet_sent,
                    %StarGladiatorInfo{
                      slot: :MOON,
                      result: :SAVED,
                      designation: {:map_name, "prontera"}
                    }, :gameplay},
                   1000

    simulate_incoming_message(pid, %SkillCast{skill_id: 434, level: 2, target_id: target})

    assert_receive {:packet_sent,
                    %StarGladiatorInfo{
                      slot: :MOON,
                      result: :SAVED,
                      designation: {:class_id, 1002}
                    }, :gameplay},
                   5000
  end

  defp watch_nearby do
    test = self()
    probe = spawn_link(fn -> observe(test) end)
    on_exit(fn -> send(probe, :stop) end)

    start_player_session(
      character: gladiator(4046),
      connection_pid: probe,
      map_name: "prontera",
      position: {150, 151}
    )
  end

  defp observe(test) do
    receive do
      :stop -> :ok
      {:send, _, {_, %StarGladiatorInfo{}}} -> send(test, :leaked_designation)
      _ -> observe(test)
    end
  end
end
