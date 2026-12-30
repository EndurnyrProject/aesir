defmodule Aesir.ZoneServer.Unit.Player.PlayerSupervisorTest do
  # Supervised sessions use the shared database sandbox and the zone's ETS tables.
  use Aesir.DataCase, async: false

  import Aesir.Factory
  import Ecto.Query

  alias Aesir.Commons.Models.Character
  alias Aesir.Repo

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

  # The row is pushed behind what the session holds: only its logout brings it back.
  defp fall_behind(characters) do
    ids = Enum.map(characters, & &1.id)
    Repo.update_all(from(c in Character, where: c.id in ^ids), set: [last_x: 1, last_y: 1])
  end

  defp saved_position(character) do
    row = Repo.get!(Character, character.id)
    {row.last_x, row.last_y}
  end

  test "re-entry logs the replaced session out, saving what it held" do
    character = insert(:character)
    args = [character: character, connection_pid: self()]
    {:ok, old} = PlayerSupervisor.start_player(args)
    fall_behind([character])

    assert {:ok, replacement} = PlayerSupervisor.start_player(args)

    refute Process.alive?(old)
    assert saved_position(character) == {character.last_x, character.last_y}
    GenServer.stop(replacement)
  end

  test "stopping every session logs each player out, saving what it held" do
    characters = insert_pair(:character)

    sessions =
      for character <- characters do
        {:ok, pid} = PlayerSupervisor.start_player(character: character, connection_pid: self())
        pid
      end

    fall_behind(characters)

    assert :ok = PlayerSupervisor.stop_all()

    refute Enum.any?(sessions, &Process.alive?/1)

    for character <- characters do
      assert saved_position(character) == {character.last_x, character.last_y}
    end
  end
end
