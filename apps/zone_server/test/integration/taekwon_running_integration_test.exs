defmodule Aesir.ZoneServer.Integration.TaekwonRunningIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase

  alias Aesir.Net.MoveRequest
  alias Aesir.Net.SkillCast
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  test "a run started and stopped by packets moves the runner and earns Spurt" do
    character =
      Aesir.Factory.insert(:character,
        class: 4046,
        base_level: 50,
        job_level: 40,
        hp: 500,
        sp: 300,
        learned_skills: %{"411" => 7}
      )

    player =
      start_player_session(character: character, position: {150, 150}, map_name: "prontera")

    run = %SkillCast{skill_id: 411, target_id: character.id, level: 7}

    simulate_incoming_message(player.pid, run)

    assert eventually(fn ->
             state = get_player_state(player.pid)
             state.running != nil and {state.x, state.y} != {150, 150}
           end)

    # A walk request goes nowhere while running.
    walking = get_player_state(player.pid)
    simulate_incoming_message(player.pid, %MoveRequest{dest_x: 140, dest_y: 140})
    assert get_player_state(player.pid).walk_target == walking.walk_target

    assert eventually(fn ->
             PlayerState.act_ready?(
               get_player_state(player.pid),
               System.monotonic_time(:millisecond)
             )
           end)

    simulate_incoming_message(player.pid, run)

    assert eventually(fn ->
             state = get_player_state(player.pid)
             state.movement_state == :standing and state.running == nil
           end)

    refute StatusStorage.has_status?(:player, character.id, :sc_run)
    assert StatusStorage.has_status?(:player, character.id, :sc_spurt)
  end
end
