defmodule Aesir.ZoneServer.Gm.Commands.ResetSkillTest do
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Gm.Commands.ResetSkill
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @char_id System.unique_integer([:positive])

  defp ctx(overrides \\ []) do
    game_state = struct(%PlayerState{character_id: @char_id, character_name: "Gm"}, overrides)
    %{game_state: game_state, connection_pid: self()}
  end

  test "name" do
    assert ResetSkill.name() == "resetskill"
  end

  test "sends {:reset_skills} to the caller's session" do
    DirectoryHelpers.receive_as(@char_id)

    assert {:ok, "Skills reset"} = ResetSkill.execute([], ctx())
    assert_receive {:progression, {:reset_skills}}
  end

  test "ignores extra args" do
    DirectoryHelpers.receive_as(@char_id)

    assert {:ok, "Skills reset"} = ResetSkill.execute(["anything"], ctx())
    assert_receive {:progression, {:reset_skills}}
  end

  test "requests a skill reset even with a mounted cart" do
    DirectoryHelpers.receive_as(@char_id)

    assert {:ok, "Skills reset"} = ResetSkill.execute([], ctx(cart_type: 1))
    assert_receive {:progression, {:reset_skills}}
  end
end
