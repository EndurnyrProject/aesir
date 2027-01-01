defmodule Aesir.ZoneServer.Gm.LocalBroadcastTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Aesir.Commons.Auth
  alias Aesir.Net.ChatNotice
  alias Aesir.ZoneServer.Announcement
  alias Aesir.ZoneServer.Gm.Dispatcher
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  setup :set_mimic_from_context
  setup :verify_on_exit!

  test "scope words stay local" do
    ctx = %{
      game_state: %PlayerState{character_name: "Host", account_id: 14, map_name: "geffen"},
      connection_pid: self()
    }

    stub(Auth, :get_account, fn 14 -> %{group_id: 2} end)

    expect(Announcement, :to_map, fn "geffen", opts ->
      assert %{source_name: "Host", text: "all blue  welcome", style: :CENTER, color: 0} = opts
      :ok
    end)

    Dispatcher.dispatch("@MapAnnounce all blue  welcome", ctx)
    assert_received {:send, :world, {:chat_notice, %ChatNotice{kind: :INFO}}}
    Dispatcher.dispatch("localbroadcast  ", ctx)

    assert_received {:send, :world,
                     {:chat_notice, %ChatNotice{kind: :ERROR, text: "Usage:" <> _}}}

    stub(Auth, :get_account, fn 14 -> %{group_id: 0} end)

    for token <- ["mapannounce", "LOCALBROADCAST"] do
      Dispatcher.dispatch(token <> " private", ctx)

      assert_received {:send, :world,
                       {:chat_notice, %ChatNotice{text: "Insufficient permission"}}}
    end
  end
end
