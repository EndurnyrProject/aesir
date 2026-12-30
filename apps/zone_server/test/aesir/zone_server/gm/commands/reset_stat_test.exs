defmodule Aesir.ZoneServer.Gm.Commands.ResetStatTest do
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Gm.Commands.ResetStat
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @char_id System.unique_integer([:positive])

  defp ctx(overrides \\ []) do
    game_state = struct(%PlayerState{character_id: @char_id, character_name: "Gm"}, overrides)
    %{game_state: game_state, connection_pid: self()}
  end

  test "name" do
    assert ResetStat.name() == "resetstat"
  end

  test "sends {:reset_stats} to the caller's session" do
    DirectoryHelpers.receive_as(@char_id)

    assert {:ok, "Stats reset"} = ResetStat.execute([], ctx())
    assert_receive {:progression, {:reset_stats}}
  end

  test "ignores extra args" do
    DirectoryHelpers.receive_as(@char_id)

    assert {:ok, "Stats reset"} = ResetStat.execute(["anything"], ctx())
    assert_receive {:progression, {:reset_stats}}
  end
end
