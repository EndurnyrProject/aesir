defmodule Aesir.ZoneServer.Integration.TaekwonStanceIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase

  alias Aesir.Net.SkillCast
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  test "an armed Counter Kick selects the attack target and spends SP only once" do
    character =
      Aesir.Factory.insert(:character,
        class: 4046,
        base_level: 45,
        job_level: 30,
        hp: 300,
        sp: 80,
        str: 40,
        int: 35,
        learned_skills: %{"418" => 1, "419" => 1}
      )

    player =
      start_player_session(character: character, position: {150, 150}, map_name: "prontera")

    mob = start_mob_session(position: {151, 150}, hp: 1_000, max_hp: 1_000)

    cast = %SkillCast{skill_id: 419, target_id: character.id, level: 1}

    simulate_incoming_message(player.pid, %SkillCast{
      skill_id: 418,
      target_id: character.id,
      level: 1
    })

    assert eventually(fn ->
             StatusStorage.has_status?(:player, character.id, :sc_readycounter)
           end)

    :sys.replace_state(player.pid, fn session ->
      :rand.seed(:exsss, {1, 1, 1})
      now = System.monotonic_time(:millisecond)
      armed = TaekwonCombo.open_from_swing(session.game_state, :hit, now)
      %{session | game_state: %{armed | combat_target_id: mob.unit_id}}
    end)

    before_sp = get_player_state(player.pid).stats.current_state.sp
    simulate_incoming_message(player.pid, cast)

    assert eventually(fn ->
             state = get_player_state(player.pid)
             state.taekwon_combo == nil and state.stats.current_state.sp == before_sp - 14
           end)

    assert eventually(fn -> get_mob_state(mob.pid).hp < 1_000 end)

    assert eventually(fn ->
             PlayerState.act_ready?(
               get_player_state(player.pid),
               System.monotonic_time(:millisecond)
             )
           end)

    simulate_incoming_message(player.pid, cast)
    assert get_player_state(player.pid).stats.current_state.sp == before_sp - 14
  end
end
