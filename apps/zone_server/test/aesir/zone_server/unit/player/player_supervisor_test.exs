defmodule Aesir.ZoneServer.Unit.Player.PlayerSupervisorTest do
  # Supervised sessions use the shared database sandbox and the zone's ETS tables.
  use Aesir.DataCase, async: false

  import Aesir.Factory

  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerSupervisor
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @moduletag :capture_log

  test "a competing child cannot publish over the session that won the start" do
    character = insert(:character)
    args = [character: character, connection_pid: self()]
    owner = start_supervised!({PlayerSession, args})
    :ok = PlayerSession.toggle_attack_immune(owner)
    assert PlayerSession.get_state(owner).game_state.attack_immune

    assert {:error, {:already_started, ^owner}} = PlayerSession.start_link(args)
    assert UnitRegistry.get_player_pid(character.id) == {:ok, owner}
    assert :immune in UnitRegistry.combat_flags(character.id)
    GenServer.stop(owner)
  end

  test "re-entry replaces the owner even after logout has removed the player row" do
    character = insert(:character)
    args = [character: character, connection_pid: self()]
    {:ok, old} = PlayerSupervisor.start_player(args)
    :ok = UnitRegistry.detach_unit(:player, character.id)

    assert {:ok, replacement} = PlayerSupervisor.start_player(args)
    refute Process.alive?(old)
    assert replacement != old
    assert UnitRegistry.get_player_pid(character.id) == {:ok, replacement}
    assert UnitRegistry.get_char_id_by_account(character.account_id) == {:ok, character.id}
    assert UnitRegistry.unit_type_for(character.id) == {:ok, :player}
    GenServer.stop(replacement)
  end
end
