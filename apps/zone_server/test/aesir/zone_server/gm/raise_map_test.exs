defmodule Aesir.ZoneServer.Gm.RaiseMapTest do
  use ExUnit.Case, async: false
  import Aesir.TestEtsSetup
  alias Aesir.ZoneServer.Unit.Player.Handlers.HealthHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  setup :setup_ets_tables

  test "a later death is not the selected corpse" do
    SpatialIndex.add_player(6206, 100, 100, "prontera")

    player = %PlayerState{
      character_id: 6206,
      map_name: "prontera",
      action_state: :dead,
      last_death_epoch: 2
    }

    state = %SessionState{game_state: player, connection_pid: self()}
    assert {:reply, :skipped, ^state} = HealthHandler.raise_on_map("prontera", {self(), 1}, state)
    assert {:reply, :skipped, ^state} = HealthHandler.raise_on_map("geffen", {self(), 2}, state)
    refute_received {:send, _, _}
  end
end
