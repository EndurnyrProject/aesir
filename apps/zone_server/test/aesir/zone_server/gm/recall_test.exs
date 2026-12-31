defmodule Aesir.ZoneServer.Gm.RecallTest do
  use ExUnit.Case, async: false
  alias Aesir.ZoneServer.Gm.Commands.Recall
  alias Aesir.ZoneServer.Gm.Groups
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  test "lost response after numeric recall never becomes success" do
    parent = self()
    player = %PlayerState{character_id: 6190, account_id: 9001, character_name: "Special Guest"}

    pid =
      spawn(fn ->
        receive do
          {:"$gen_call", _, {:gm_move, :recall, _, _, cell}} -> send(parent, {:received, cell})
        end
      end)

    {:ok, _} = Directory.register(player, pid)
    {:ok, group} = Groups.fetch(99)

    :ok =
      Recall.execute(["6190"], %{
        game_state: %{map_name: "prontera", x: 100, y: 200},
        issuer_group: group
      })

    assert_receive {:received, {"prontera", 100, 200}}, 1500

    assert_receive {:send, :world, {:chat_notice, %{text: "Recall unconfirmed.", kind: :ERROR}}},
                   1500
  end
end
