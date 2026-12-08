defmodule Aesir.ZoneServer.Unit.Player.PlayerStateCombatFlagsTest do
  use ExUnit.Case, async: true

  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Unit.Player.PlayerState

  test "combat flags combine the login bans and session immunity" do
    bans = MapSet.new([:pvm, :pvp])

    assert PlayerState.combat_flags(build(:player_state, combat_bans: bans)) == bans

    assert PlayerState.combat_flags(build(:player_state, attack_immune: true)) ==
             MapSet.new([:immune])

    assert PlayerState.combat_flags(build(:player_state, combat_bans: bans, attack_immune: true)) ==
             MapSet.new([:pvm, :pvp, :immune])

    assert PlayerState.combat_flags(build(:player_state)) == MapSet.new()
  end
end
