defmodule Aesir.ZoneServer.Gm.RecallAllTest do
  use ExUnit.Case, async: false
  alias Aesir.ZoneServer.Gm.Commands.RecallAll
  alias Aesir.ZoneServer.Gm.Groups
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  test "one summary separates restrictions, skipped cells and lost responses" do
    for {result, id} <-
          Enum.with_index(
            [
              :moved,
              {:error, :nowarp},
              {:error, :higher_rank},
              {:error, :same_cell},
              :unconfirmed
            ],
            6200
          ) do
      pid =
        spawn(fn ->
          receive do
            {:"$gen_call", from, {:gm_move, :recall, _, _, {"prontera", 100, 200}}} ->
              GenServer.reply(from, result)
          end
        end)

      {:ok, _} =
        Directory.register(
          %PlayerState{character_id: id, account_id: id, character_name: "Guest#{id}"},
          pid
        )
    end

    {:ok, group} = Groups.fetch(99)

    :ok =
      RecallAll.execute([], %{
        game_state: %{account_id: 1, map_name: "prontera", x: 100, y: 200},
        issuer_group: group
      })

    assert_receive {:send, :world,
                    {:chat_notice,
                     %{text: "Moved: 1, restricted: 2, skipped: 1, failed: 0, unconfirmed: 1"}}},
                   2000

    refute_received {:send, :world, {:chat_notice, _}}
  end
end
