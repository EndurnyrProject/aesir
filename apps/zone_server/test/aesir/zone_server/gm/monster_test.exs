defmodule Aesir.ZoneServer.Gm.MonsterTest do
  use ExUnit.Case, async: false
  use Mimic
  alias Aesir.Commons.Auth
  alias Aesir.Net.ChatNotice
  alias Aesir.ZoneServer.Gm.Dispatcher
  alias Aesir.ZoneServer.Gm.Operation
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  setup :set_mimic_from_context

  test "unavailable map reports zero confirmed spawns once, only to the issuing session" do
    ctx = %{
      game_state: %PlayerState{account_id: 1, character_id: 2, map_name: "missing", x: 2, y: 2},
      connection_pid: self()
    }

    stub(Auth, :get_account, fn 1 -> %{group_id: 99} end)
    Dispatcher.dispatch("monster poring 2", ctx)

    assert_receive {:send, :world,
                    {:chat_notice, %ChatNotice{kind: :ERROR, text: "Spawned 0/2."}}},
                   1000

    refute_received {:send, _, _}
    stub(Auth, :get_account, fn 1 -> %{group_id: 0} end)
    Dispatcher.dispatch("monster poring", ctx)
    assert_received {:send, :world, {:chat_notice, %ChatNotice{text: "Insufficient permission"}}}
  end

  test "worker failure produces only one uncertain outcome" do
    assert :ok =
             Operation.start(
               %{game_state: %PlayerState{}, connection_pid: self()},
               "monster",
               fn -> exit(:timeout) end
             )

    assert_receive {:send, :world, {:chat_notice, %ChatNotice{kind: :ERROR}}}, 1000
    refute_received {:send, _, _}
  end
end
