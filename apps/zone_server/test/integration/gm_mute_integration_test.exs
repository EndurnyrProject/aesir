defmodule Aesir.ZoneServer.Integration.GmMuteIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase
  import Aesir.Factory, only: [insert: 2]
  alias Aesir.Commons.Models.Account
  alias Aesir.Net.GmCommand
  alias Aesir.Repo

  test "self-mute returns both private notices and blocks further commands" do
    character = insert(:castle_owner_character, name: "Quiet Staff", class: 7)
    account = Repo.get!(Account, character.account_id)
    Repo.update!(Ecto.Changeset.change(account, group_id: 99))

    gm =
      start_player_session(
        character: character,
        map_name: "prontera",
        position: {150, 150},
        connection_pid: self()
      )

    on_exit(fn -> end_player_session(gm) end)
    simulate_incoming_message(gm.pid, %GmCommand{command: "unmute Quiet Staff"})
    assert_receive {:send, :world, {:chat_notice, %{text: "Sanction refused: not_muted."}}}, 5000
    simulate_incoming_message(gm.pid, %GmCommand{command: "mute +2 Quiet Staff"})
    assert_receive {:send, :world, {:chat_notice, %{text: "Muted for 2 minute(s)."}}}, 5000

    assert_receive {:send, :world,
                    {:chat_notice, %{text: "Quiet Staff: Muted for 2 minute(s)."}}},
                   5000

    simulate_incoming_message(gm.pid, %GmCommand{command: "jailtime"})
    assert_receive {:send, :world, {:chat_notice, %{text: "@jailtime failed."}}}
    assert get_player_state(gm.pid).manner == -2
  end
end
