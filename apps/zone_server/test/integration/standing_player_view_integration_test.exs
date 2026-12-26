defmodule Aesir.ZoneServer.Integration.StandingPlayerViewIntegrationTest do
  @moduledoc """
  A player who has not moved since others came into its view: they receive what
  it does, those who left do not, and it can ask for their names.
  """
  use Aesir.ZoneServer.IntegrationCase

  alias Aesir.Net.ChatLine
  alias Aesir.Net.ChatSend
  alias Aesir.Net.NameRequest
  alias Aesir.Net.NameResponse

  setup do
    standing = start_player("Standing", {150, 150})
    newcomer = start_player("Newcomer", {152, 150})

    assert eventually(fn ->
             standing.character.id in get_player_state(newcomer.pid).visible_players
           end)

    %{standing: standing, newcomer: newcomer}
  end

  test "a newcomer hears the standing player, until it warps away", ctx do
    assert heard(ctx.standing, "hello") == ["Newcomer", "Standing"]

    PlayerSession.warp(ctx.newcomer.pid, "prontera", 50, 50)
    assert eventually(fn -> get_player_state(ctx.newcomer.pid).x == 50 end)

    assert heard(ctx.standing, "bye") == ["Standing"]
  end

  test "the standing player gets the newcomer's name", ctx do
    id = ctx.newcomer.character.id
    simulate_incoming_message(ctx.standing.pid, %NameRequest{entity_id: id})

    assert_receive {:sent, "Standing", %NameResponse{gid: ^id, name: "Newcomer"}}, 500
  end

  test "the standing player gets the name of a monster that came up to it", ctx do
    mob = start_mob_session(position: {153, 150}, map_name: "prontera")
    refute mob.unit_id in get_player_state(ctx.standing.pid).visible_mobs

    simulate_incoming_message(ctx.standing.pid, %NameRequest{entity_id: mob.unit_id})

    id = mob.unit_id
    assert_receive {:sent, "Standing", %NameResponse{gid: ^id}}, 500
  end

  # Who receives a line the speaker says.
  defp heard(speaker, text) do
    simulate_incoming_message(speaker.pid, %ChatSend{channel: :CHAT_LOCAL, text: text})
    text |> listeners() |> Enum.sort()
  end

  defp listeners(text) do
    receive do
      {:sent, name, %ChatLine{text: ^text}} -> [name | listeners(text)]
    after
      200 -> []
    end
  end

  defp start_player(name, position) do
    test_pid = self()

    start_player_session(
      id: System.unique_integer([:positive]),
      name: name,
      map_name: "prontera",
      position: position,
      connection_pid: spawn_link(fn -> connection(test_pid, name) end)
    )
  end

  defp connection(test_pid, name) do
    receive do
      {:send, _channel, {_tag, packet}} -> send(test_pid, {:sent, name, packet})
      _other -> :ok
    end

    connection(test_pid, name)
  end
end
