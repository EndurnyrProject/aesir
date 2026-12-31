defmodule Aesir.ZoneServer.Integration.MuteLifecycleIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase
  import Aesir.Factory, only: [insert: 2]
  alias Aesir.Commons.Models.Character
  alias Aesir.Net.ChatSend
  alias Aesir.Repo
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.Handlers.SanctionHandler

  test "a restored mute keeps the pending minute and only blocks outgoing speech" do
    character = insert(:castle_owner_character, name: "Quiet", class: 7, manner: -2)

    player =
      start_player_session(character: character, map_name: "prontera", position: {150, 150})

    StatusStorage.update_next_tick(
      :player,
      character.id,
      :sc_nochat,
      System.monotonic_time(:millisecond) + 32_000
    )

    GenServer.stop(player.pid)
    saved = Repo.get!(Character, character.id)
    assert saved.manner == -2
    back = start_player_session(character: saved, connection_pid: self())

    other =
      start_player_session(id: 5393, name: "Friend", map_name: "prontera", position: {151, 150})

    on_exit(fn ->
      end_player_session(back)
      end_player_session(other)
    end)

    assert %{val1: 15, next_tick_at: due} =
             StatusStorage.get_status(:player, character.id, :sc_nochat)

    assert (due - System.monotonic_time(:millisecond)) in 1..32_000

    for channel <- [:CHAT_LOCAL, :CHAT_WHISPER, :CHAT_PARTY, :CHAT_GUILD, :CHAT_TRADE] do
      simulate_incoming_message(back.pid, %ChatSend{
        text: "blocked",
        channel: channel,
        whisper_to: "Friend"
      })
    end

    assert get_player_state(back.pid).manner == -2

    simulate_incoming_message(other.pid, %ChatSend{
      text: "incoming",
      channel: :CHAT_WHISPER,
      whisper_to: "Quiet"
    })

    assert_receive {:send, :world, {:chat_line, %{text: "incoming"}}}, 2000
    refute_received {:send, :world, {:chat_line, %{text: "blocked"}}}

    :sys.replace_state(back.pid, fn state ->
      {state, {:ok, 0}} = SanctionHandler.mute(state, :unmute)
      state
    end)

    simulate_incoming_message(back.pid, %ChatSend{text: "free", channel: :CHAT_LOCAL})
    assert_receive {:send, :world, {:chat_line, %{text: "free"}}}, 2000
  end
end
