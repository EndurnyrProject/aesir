defmodule Aesir.ZoneServer.Gm.Commands.MonsterIgnoreTest do
  # The player session uses the shared DB sandbox; ETS setup warms the shared NPC warp index.
  use Aesir.DataCase, async: false

  import Aesir.Factory, only: [insert: 2]
  import Aesir.TestEtsSetup, only: [setup_ets_tables: 1]
  import Aesir.ZoneServer.Factory, only: [build: 2]

  alias Aesir.Net.ChatNotice
  alias Aesir.Net.GmCommand
  alias Aesir.ZoneServer.Gm.Dispatcher
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.UnitRegistry

  test "Event Manager cannot toggle attack immunity with either command name" do
    account = insert(:account, group_id: 4)
    ctx = %{game_state: build(:player_state, account_id: account.id), connection_pid: self()}

    for command <- ["@monsterignore", "@battleignore"] do
      Dispatcher.dispatch(command, ctx)

      assert_received {:send, :world,
                       {:chat_notice, %ChatNotice{kind: :ERROR, text: "Insufficient permission"}}}

      refute_received {:"$gen_cast", {:skill, :toggle_attack_immune}}
    end
  end

  describe "queued immunity commands" do
    setup :setup_ets_tables

    test "Admin receives notices in toggle order and ends with immunity off" do
      account = insert(:account, group_id: 99)
      character = insert(:character, account: account)

      {:ok, pid} =
        start_supervised({PlayerSession, %{character: character, connection_pid: self()}})

      :sys.replace_state(pid, &put_in(&1.game_state.pending_map_load, nil))
      :ok = :sys.suspend(pid)
      PlayerSession.deliver_message(pid, %GmCommand{command: "@monsterignore"})
      PlayerSession.deliver_message(pid, %GmCommand{command: "@battleignore"})
      :ok = :sys.resume(pid)

      assert_receive {:send, :world, {:chat_notice, first_notice}}, 1000
      assert_receive {:send, :world, {:chat_notice, second_notice}}, 1000

      assert %ChatNotice{kind: :INFO, text: "You are now immune to attacks."} = first_notice
      assert %ChatNotice{kind: :INFO, text: "Returned to normal state."} = second_notice

      assert %{game_state: %{attack_immune: false}} = PlayerSession.get_state(pid)
      refute :immune in UnitRegistry.combat_flags(character.id)
      refute_received {:send, :world, {:chat_notice, _notice}}
    end
  end
end
