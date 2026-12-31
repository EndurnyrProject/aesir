defmodule Aesir.ZoneServer.Integration.GmJumpIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase
  alias Aesir.ZoneServer.Gm.Commands.JumpTo
  alias Aesir.ZoneServer.Gm.Groups

  test "a unique multiword prefix moves only the visitor" do
    gm =
      start_player_session(
        id: 6184,
        name: "Visitor",
        map_name: "prontera",
        position: {150, 150},
        connection_pid: self()
      )

    target =
      start_player_session(
        id: 6185,
        name: "High Rank",
        map_name: "prontera",
        position: {155, 155},
        connection_pid: self()
      )

    on_exit(fn ->
      end_player_session(gm)
      end_player_session(target)
    end)

    {:ok, group} = Groups.fetch(3)

    :ok =
      JumpTo.execute(["high", "ra"], %{game_state: get_player_state(gm.pid), issuer_group: group})

    assert_receive {:send, :world, {:chat_notice, %{text: "Jumped to High Rank."}}}, 5000
    assert %{x: 155, y: 155} = get_player_state(gm.pid)
    assert %{x: 155, y: 155} = get_player_state(target.pid)
  end
end
