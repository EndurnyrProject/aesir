defmodule Aesir.ZoneServer.Unit.Player.PlayerSessionAttackImmunityTest do
  # TestEtsSetup warms the shared NPC warp index; the session uses the shared DB sandbox.
  use Aesir.DataCase, async: false
  use Mimic

  import Aesir.Factory
  import Aesir.TestEtsSetup
  import Aesir.TestWait, only: [assert_eventually: 1]

  alias Aesir.Net.MapLoaded
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Skill.PortalAccess
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  test "toggling attack immunity publishes and removes it without clearing combat bans" do
    bans = MapSet.new([:pvm, :pvp])
    stub(PortalAccess, :combat_bans, fn 37 -> bans end)
    character = insert(:character, account: build(:account, group_id: 37))

    {:ok, pid} =
      start_supervised({PlayerSession, %{character: character, connection_pid: self()}})

    assert UnitRegistry.combat_flags(character.id) == bans

    assert :ok = PlayerSession.toggle_attack_immune(pid)

    assert %{game_state: %{attack_immune: true, combat_bans: ^bans}} =
             PlayerSession.get_state(pid)

    assert UnitRegistry.combat_flags(character.id) == MapSet.new([:pvm, :pvp, :immune])

    assert :ok = PlayerSession.toggle_attack_immune(pid)

    assert %{game_state: %{attack_immune: false, combat_bans: ^bans}} =
             PlayerSession.get_state(pid)

    assert UnitRegistry.combat_flags(character.id) == bans
  end

  test "attack immunity survives a map change" do
    destination = "immunity_dest"
    :ets.insert(EtsTable.table_for(:map_cache), {destination, MapData.new(destination, 20, 20)})

    character = insert(:character, last_map: "prontera", last_x: 150, last_y: 150)

    {:ok, pid} =
      start_supervised({PlayerSession, %{character: character, connection_pid: self()}})

    PlayerSession.deliver_message(pid, %MapLoaded{})

    assert_eventually(fn ->
      SpatialIndex.get_position(character.id) == {:ok, {150, 150, "prontera"}}
    end)

    PlayerSession.toggle_attack_immune(pid)
    PlayerSession.warp(pid, destination, 10, 10)

    assert %{game_state: %{map_name: ^destination, pending_map_load: :warp}} =
             PlayerSession.get_state(pid)

    PlayerSession.deliver_message(pid, %MapLoaded{})

    assert_eventually(fn ->
      SpatialIndex.get_position(character.id) == {:ok, {10, 10, destination}}
    end)

    assert %{game_state: %{map_name: ^destination, pending_map_load: nil, attack_immune: true}} =
             PlayerSession.get_state(pid)

    assert :immune in UnitRegistry.combat_flags(character.id)
  end
end
