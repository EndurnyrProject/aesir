defmodule Aesir.ZoneServer.Integration.GmRecallIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase
  alias Aesir.ZoneServer.Gm.Commands.Recall
  alias Aesir.ZoneServer.Gm.Groups
  alias Aesir.ZoneServer.Unit.Player.PlayerSession

  test "recalling a dead player uses restart recovery" do
    target =
      start_player_session(
        id: 6186,
        name: "Recalled",
        map_name: "prontera",
        position: {155, 155},
        connection_pid: self()
      )

    on_exit(fn -> end_player_session(target) end)
    PlayerSession.apply_damage(target.pid, 1_000_000, nil)
    assert get_player_state(target.pid).action_state == :dead
    {:ok, group} = Groups.fetch(99)

    :ok =
      Recall.execute(["Recalled"], %{
        game_state: %{map_name: "prontera", x: 150, y: 150},
        issuer_group: group
      })

    assert_receive {:send, :world, {:chat_notice, %{text: "Recalled Recalled."}}}, 5000
    assert %{x: 150, y: 150, action_state: :idle} = get_player_state(target.pid)
  end
end
