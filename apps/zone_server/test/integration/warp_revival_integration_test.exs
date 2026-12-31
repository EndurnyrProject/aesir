defmodule Aesir.ZoneServer.Integration.WarpRevivalIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase
  alias Aesir.ZoneServer.Unit.Player.PlayerSession

  test "same-map warp restores restart vitals without moving to the save point" do
    player =
      start_player_session(
        id: 6183,
        name: "Mover",
        map_name: "prontera",
        position: {150, 150},
        connection_pid: self()
      )

    on_exit(fn -> end_player_session(player) end)
    PlayerSession.apply_damage(player.pid, 1_000_000, nil)
    dead = get_player_state(player.pid)
    assert dead.action_state == :dead
    PlayerSession.warp(player.pid, "prontera", 155, 155)
    moved = get_player_state(player.pid)
    assert {moved.x, moved.y, moved.action_state} == {155, 155, :idle}
    assert moved.stats.current_state.hp == 1 + div(dead.stats.derived_stats.max_hp, 2)
  end
end
