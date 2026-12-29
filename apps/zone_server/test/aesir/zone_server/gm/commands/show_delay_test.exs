defmodule Aesir.ZoneServer.Gm.Commands.ShowDelayTest do
  # The supervised player session shares the test's DB sandbox.
  use Aesir.DataCase, async: false
  use Mimic

  import Aesir.Factory, only: [insert: 2]
  import Aesir.TestEtsSetup, only: [setup_ets_tables: 1]

  alias Aesir.Net.ChatNotice
  alias Aesir.Net.GmCommand
  alias Aesir.ZoneServer.Gm.Dispatcher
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

  test "Player and VIP can toggle through their group grants" do
    for group_id <- [0, 5] do
      account = insert(:account, group_id: group_id)

      stub(PlayerSession, :toggle_show_delay, fn pid ->
        send(pid, :toggled)
        :ok
      end)

      Dispatcher.dispatch("showdelay", ctx(account))
      assert_received :toggled
      refute_received {:send, :world, {:chat_notice, _}}
    end
  end

  test "an account without a grant cannot toggle" do
    reject(&PlayerSession.toggle_show_delay/1)
    Dispatcher.dispatch("showdelay", ctx(insert(:account, group_id: 777)))

    assert_receive {:send, :world,
                    {:chat_notice, %ChatNotice{kind: :ERROR, text: "Insufficient permission"}}}
  end

  defp ctx(account) do
    %{game_state: %PlayerState{character_id: 1, account_id: account.id}, connection_pid: self()}
  end
end
