defmodule Aesir.ZoneServer.Integration.CastWalkDelayIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase

  @moduletag :capture_log

  alias Aesir.Net.ActionRequest
  alias Aesir.Net.MoveRequest
  alias Aesir.Net.SkillCast
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobSession

  @blessing 34

  setup do
    player =
      start_player_session(
        position: {150, 150},
        class: 8,
        base_level: 99,
        learned_skills: %{@blessing => 1},
        sp: 500,
        max_sp: 500
      )

    on_exit(fn -> end_player_session(player) end)

    simulate_incoming_message(player.pid, %SkillCast{
      skill_id: @blessing,
      level: 1,
      target_id: player.character.id
    })

    assert eventually(fn ->
             StatusStorage.has_status?(:player, player.character.id, :sc_blessing)
           end)

    %{player: player, held_until: get_player_state(player.pid).walk_delay_until}
  end

  test "a walk asked for right after a cast starts once the hold ends", %{
    player: player,
    held_until: held_until
  } do
    simulate_incoming_message(player.pid, %MoveRequest{dest_x: 153, dest_y: 150})
    assert get_player_state(player.pid).movement_state == :standing

    assert eventually(fn -> get_player_state(player.pid).movement_state == :moving end)
    assert System.monotonic_time(:millisecond) >= held_until
  end

  test "an attack on a far target right after a cast walks up to it once the hold ends", %{
    player: player,
    held_until: held_until
  } do
    mob = start_mob_session(position: {154, 150}, hp: 100_000, max_hp: 100_000)
    on_exit(fn -> end_mob_session(mob) end)

    simulate_incoming_message(player.pid, %ActionRequest{target_id: mob.unit_id, action: 7})
    held = get_player_state(player.pid)
    assert held.movement_state == :standing
    assert held.combat_target_id == mob.unit_id

    assert eventually(fn -> get_player_state(player.pid).movement_state == :moving end)
    assert System.monotonic_time(:millisecond) >= held_until
    assert eventually(fn -> MobSession.get_state(mob.pid).hp < 100_000 end, 4_000)
  end

  test "a walk asked for during the hold drops the held attack walk", %{player: player} do
    mob = start_mob_session(position: {154, 150}, hp: 100_000, max_hp: 100_000)
    on_exit(fn -> end_mob_session(mob) end)

    simulate_incoming_message(player.pid, %ActionRequest{target_id: mob.unit_id, action: 7})
    simulate_incoming_message(player.pid, %MoveRequest{dest_x: 148, dest_y: 150})

    assert eventually(fn -> get_player_state(player.pid).x == 148 end, 4_000)
    assert get_player_state(player.pid).combat_target_id == nil
  end
end
