defmodule Aesir.ZoneServer.Unit.UnitRegistryCombatFlagsTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  test "registration stores only non-empty combat flags and owner unregister removes them" do
    player = build(:player_state)
    char_id = player.character_id
    table = EtsTable.table_for(:unit_registry)
    key = {:combat_flags, char_id}
    flags = MapSet.new([:pvp, :immune])

    assert :ok = UnitRegistry.register_player(player, self())
    assert :ets.lookup(table, key) == []

    flagged_player = %{player | combat_bans: MapSet.new([:pvp]), attack_immune: true}
    assert :ok = UnitRegistry.register_player(flagged_player, self())
    assert :ets.lookup(table, key) == [{key, flags}]
    assert UnitRegistry.combat_flags(char_id) == flags

    assert :ok = UnitRegistry.unregister_player(char_id, self())
    assert :ets.lookup(table, key) == []
    assert UnitRegistry.combat_flags(char_id) == MapSet.new()
  end

  test "put_combat_flags from a superseded session leaves the new session's flags" do
    owner_a = self()
    owner_b = start_supervised!({Agent, fn -> nil end})
    player = build(:player_state, combat_bans: MapSet.new([:pvm]))
    char_id = player.character_id
    replacement = %{player | combat_bans: MapSet.new([:pvp])}

    assert :ok = UnitRegistry.register_player(player, owner_a)
    assert :ok = UnitRegistry.register_player(replacement, owner_b)
    assert UnitRegistry.combat_flags(char_id) == MapSet.new([:pvp])

    assert :ok = UnitRegistry.put_combat_flags(char_id, owner_a, MapSet.new([:immune]))
    assert UnitRegistry.combat_flags(char_id) == MapSet.new([:pvp])

    assert :ok = UnitRegistry.unregister_player(char_id, owner_a)
    assert UnitRegistry.combat_flags(char_id) == MapSet.new([:pvp])
    assert UnitRegistry.get_player_pid(char_id) == {:ok, owner_b}
  end

  test "put_combat_flags by the owner deletes the row when the set becomes empty" do
    player = build(:player_state)
    char_id = player.character_id
    table = EtsTable.table_for(:unit_registry)
    key = {:combat_flags, char_id}
    flags = MapSet.new([:immune])

    assert :ok = UnitRegistry.register_player(player, self())
    assert :ok = UnitRegistry.put_combat_flags(char_id, self(), flags)
    assert :ets.lookup(table, key) == [{key, flags}]

    assert :ok = UnitRegistry.put_combat_flags(char_id, self(), MapSet.new())
    assert :ets.lookup(table, key) == []
  end
end
