defmodule Aesir.ZoneServer.Integration.GmMapAnnouncementIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase

  alias Aesir.Net.Announcement
  alias Aesir.ZoneServer.Gm.Commands.LocalBroadcast

  test "the named message reaches the entire map and no other map" do
    parent = self()

    [issuer | _] =
      for {id, map} <- [{6101, "prontera"}, {6102, "prontera"}, {6103, "geffen"}] do
        conn = spawn_link(fn -> listen(parent, id) end)

        session =
          start_player_session(
            id: id,
            name: "Host#{id}",
            map_name: map,
            position: {150, 150},
            connection_pid: conn
          )

        on_exit(fn -> end_player_session(session) end)
        session
      end

    assert {:ok, _} =
             LocalBroadcast.execute(["all", "blue", "welcome"], %{
               game_state: get_player_state(issuer.pid),
               connection_pid: issuer.connection_pid
             })

    for id <- [6101, 6102] do
      assert_receive {^id, %Announcement{source_name: "Host6101", text: "all blue welcome"}}, 500
    end

    refute_receive {6103, %Announcement{}}
  end

  defp listen(parent, id) do
    receive do
      {:send, _, {_, %Announcement{} = packet}} -> send(parent, {id, packet})
    end
  end
end
