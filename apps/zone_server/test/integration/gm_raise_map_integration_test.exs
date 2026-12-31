defmodule Aesir.ZoneServer.Integration.GmRaiseMapIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase
  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Gm.Commands.RaiseMap
  alias Aesir.ZoneServer.Unit.Player.PlayerSession

  test "full recovery and resurrection effect happen once" do
    target =
      start_player_session(
        id: 6187,
        name: "Fallen",
        map_name: "prontera",
        position: {155, 155},
        connection_pid: self()
      )

    on_exit(fn -> end_player_session(target) end)
    PlayerSession.apply_damage(target.pid, 1_000_000, nil)
    dead = get_player_state(target.pid)
    assert dead.action_state == :dead
    :ok = RaiseMap.execute([], %{game_state: dead})
    assert_receive {:send, _, {_, %SkillEffect{skill_id: 54, level: 4}}}, 3000
    assert_receive {:send, :world, {:chat_notice, %{text: "Mercy has been shown."}}}, 3000
    assert_receive {:send, :world, {:chat_notice, %{text: "Raised: 1, unconfirmed: 0"}}}, 3000
    stats = get_player_state(target.pid).stats
    assert stats.current_state.hp == stats.derived_stats.max_hp
    assert stats.current_state.sp == stats.derived_stats.max_sp
    :ok = RaiseMap.execute([], %{game_state: dead})
    assert_receive {:send, :world, {:chat_notice, %{text: "Raised: 0, unconfirmed: 0"}}}, 3000
  end
end
