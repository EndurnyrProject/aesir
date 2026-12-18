defmodule Aesir.ZoneServer.Gm.Commands.ShowDelayTest do
  # The supervised player session shares the test's DB sandbox.
  use Aesir.DataCase, async: false
  use Mimic

  import Aesir.Factory, only: [insert: 2]
  import Aesir.TestEtsSetup, only: [setup_ets_tables: 1]

  alias Aesir.Commons.Auth
  alias Aesir.Commons.Models.Account
  alias Aesir.Net.ChatNotice
  alias Aesir.Net.GmCommand
  alias Aesir.ZoneServer.Gm.Commands.ShowDelay
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  setup :verify_on_exit!
  setup :set_mimic_from_context

  describe "queued @showdelay commands" do
    setup :setup_ets_tables

    test "reports each toggle in order and ends with delay notices off" do
      account = insert(:account, group_id: 1)
      character = insert(:character, account: account)
      pid = start_supervised!({PlayerSession, %{character: character, connection_pid: self()}})
      :sys.replace_state(pid, &put_in(&1.game_state.pending_map_load, nil))

      :ok = :sys.suspend(pid)
      PlayerSession.deliver_message(pid, %GmCommand{command: "@showdelay"})
      PlayerSession.deliver_message(pid, %GmCommand{command: "@showdelay"})
      :ok = :sys.resume(pid)

      assert_receive {:send, :world, {:chat_notice, first}}, 1000
      assert_receive {:send, :world, {:chat_notice, second}}, 1000
      assert %ChatNotice{kind: :INFO, text: "Skill delay failures are now shown."} = first
      assert %ChatNotice{kind: :INFO, text: "Skill delay failures will not be shown."} = second
      assert %{game_state: %{show_delay: false}} = PlayerSession.get_state(pid)
      refute_received {:send, :world, {:chat_notice, _notice}}
    end
  end

  test "the Player and VIP groups may not use it" do
    reject(&PlayerSession.toggle_show_delay/1)

    for group_id <- [0, 5] do
      stub(Auth, :get_account!, fn 7 -> %Account{group_id: group_id} end)
      assert ShowDelay.execute([], ctx(false)) == {:error, "Insufficient permission"}
    end
  end

  defp ctx(show_delay?) do
    %{
      game_state: %PlayerState{character_id: 1, account_id: 7, show_delay: show_delay?},
      connection_pid: self()
    }
  end
end
