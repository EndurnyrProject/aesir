defmodule Aesir.ZoneServer.Integration.GmJailIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase
  import Aesir.Factory, only: [insert: 2]
  alias Aesir.Commons.Models.Account
  alias Aesir.Net.GmCommand
  alias Aesir.Repo

  test "self confinement, discharge and immediate loss of staff grants" do
    start_per_test_map("sec_pri")
    character = insert(:castle_owner_character, name: "Two Words", class: 7)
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
    simulate_incoming_message(gm.pid, %GmCommand{command: "jailfor 2mn two WORDS"})

    assert_receive {:send, :world,
                    {:chat_notice, %{text: "Two Words: Jailed for 2 minute(s). Moved."}}},
                   5000

    assert get_player_state(gm.pid).map_name == "sec_pri"
    simulate_incoming_message(gm.pid, %Aesir.Net.MapLoaded{})
    simulate_incoming_message(gm.pid, %GmCommand{command: "discharge Two Words"})

    assert_receive {:send, :world,
                    {:chat_notice, %{text: "Two Words: Released from jail. Moved."}}},
                   5000

    simulate_incoming_message(gm.pid, %Aesir.Net.MapLoaded{})
    Repo.update!(Ecto.Changeset.change(Repo.get!(Account, account.id), group_id: 0))
    simulate_incoming_message(gm.pid, %GmCommand{command: "discharge Two Words"})
    assert_receive {:send, :world, {:chat_notice, %{text: "Insufficient permission"}}}
    simulate_incoming_message(gm.pid, %GmCommand{command: "jailtime"})
    assert_receive {:send, :world, {:chat_notice, %{text: "You are not in jail."}}}
  end
end
