defmodule Aesir.ZoneServer.Gm.JumpToTest do
  use ExUnit.Case, async: true
  alias Aesir.ZoneServer.Gm.Groups
  alias Aesir.ZoneServer.Gm.Movement
  alias Aesir.ZoneServer.Unit.Player.SessionState

  test "deferred travel is not a second success" do
    state = %SessionState{
      game_state: %Aesir.ZoneServer.Unit.Player.PlayerState{},
      connection_pid: self(),
      handoff: %{began_at: 1}
    }

    {:ok, group} = Groups.fetch(4)

    assert {:reply, :unconfirmed, ^state} =
             Movement.handle_move(:jump, %{pid: self()}, group, {"prontera", 1, 2}, state)
  end
end
