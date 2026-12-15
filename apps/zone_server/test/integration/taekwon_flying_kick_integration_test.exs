defmodule Aesir.ZoneServer.Integration.TaekwonFlyingKickIntegrationTest do
  @moduledoc """
  Flying Kick through a live session from packet ingress: a landing warp drops
  the kick after the cast settled, and a self use after a Tumbling block leaps
  at and kicks the blocked attacker.
  """

  use Aesir.ZoneServer.IntegrationCase

  import Mimic

  alias Aesir.Net.SkillCast
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Npc.Warp
  alias Aesir.ZoneServer.Npc.Warps

  @moduletag :capture_log

  # The sessions must see the stubs; this file is sync.
  setup :set_mimic_global

  setup do
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)
    :ok
  end

  test "a landing warp aborts the kick after settling the cast" do
    mob = start_mob_session(position: {154, 150}, hp: 1_000, max_hp: 1_000)

    warp =
      struct!(Warp,
        id: "flying_kick_landing",
        map: "prontera",
        to_map: "prontera",
        x: 154,
        y: 150,
        to_x: 160,
        to_y: 160
      )

    stub(Warps, :for_map, fn
      "prontera" -> {:ok, [warp]}
      map -> call_original(Warps, :for_map, [map])
    end)

    {_character, player} = kicker()
    before_sp = get_player_state(player.pid).stats.current_state.sp

    simulate_incoming_message(player.pid, %SkillCast{
      skill_id: 421,
      target_id: mob.unit_id,
      level: 7
    })

    assert eventually(fn ->
             state = get_player_state(player.pid)
             {state.x, state.y} == {160, 160}
           end)

    assert get_player_state(player.pid).stats.current_state.sp == before_sp - 10
    assert get_mob_state(mob.pid).hp == 1_000
  end

  test "a self use after a Tumbling block leaps at and kicks the blocked attacker" do
    mob = start_mob_session(position: {154, 150}, hp: 1_000, max_hp: 1_000)
    {character, player} = kicker()

    :sys.replace_state(player.pid, fn session ->
      now = System.monotonic_time(:millisecond)
      armed = TaekwonCombo.open_from_tumble(session.game_state, {:mob, mob.unit_id}, now)
      %{session | game_state: armed}
    end)

    simulate_incoming_message(player.pid, %SkillCast{
      skill_id: 421,
      target_id: character.id,
      level: 7
    })

    assert eventually(fn ->
             state = get_player_state(player.pid)
             {state.x, state.y} == {154, 150} and state.taekwon_combo == nil
           end)

    assert eventually(fn -> get_mob_state(mob.pid).hp < 1_000 end)
  end

  test "a monster's Tumbling block arms Flying Kick against the attacker for two seconds" do
    mob = start_mob_session(position: {154, 150}, hp: 1_000, max_hp: 1_000)
    {character, _player} = kicker()
    attacker = {:player, character.id}
    :ok = StatusStorage.apply_status(:mob, mob.unit_id, :sc_dodge, val1: 1)
    hit = %{dmg_type: :physical, is_short: false, skill_id: nil, attacker: attacker}

    :rand.seed(:exsss, {141, 141, 141})
    before = System.monotonic_time(:millisecond)
    assert {0, :hit} = Interpreter.absorb_hit(:mob, mob.unit_id, 100, hit)
    after_block = System.monotonic_time(:millisecond)

    assert %TaekwonCombo{target: ^attacker, deadline: deadline, generation: token} =
             get_mob_state(mob.pid).taekwon_combo

    assert deadline in (before + 2_000)..(after_block + 2_000)
    send(mob.pid, {:taekwon_combo_timeout, token})
    assert get_mob_state(mob.pid).taekwon_combo == nil
  end

  defp kicker do
    character =
      Aesir.Factory.insert(:character,
        class: 4046,
        base_level: 45,
        job_level: 30,
        hp: 300,
        sp: 200,
        str: 40,
        learned_skills: %{"421" => 7}
      )

    {character,
     start_player_session(character: character, position: {150, 150}, map_name: "prontera")}
  end
end
