defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.UnionHpTest do
  use ExUnit.Case, async: true
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Fusion
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.UnitRegistry
  setup :setup_ets_tables

  test "each charge uses the current HP and an inclusive one-fifth boundary" do
    assert Fusion.loss(:mob, 260, 1300) == 26
    assert Fusion.loss(:player, 261, 1300) == 100
    assert Fusion.loss(:player, 260, 1300) == 260
    assert Fusion.loss(:player, 161, 1300) == 161
    assert Fusion.loss(:player, 262, 1309) == 100
    assert Fusion.loss(:player, 261, 1309) == 261
    assert Fusion.loss(:homunculus, 10, 1349) == 26
  end

  test "a block still charges, a perfect dodge or plant does not" do
    player = build(:player_state)
    attacker = build(:player_combatant, unit_id: player.character_id)
    UnitRegistry.register_player(player, self())
    StatusStorage.apply_status(:player, player.character_id, :sc_fusion, val1: 1)
    Fusion.charge(attacker, :mob, :perfect_dodge, nil)
    Fusion.charge(attacker, :mob, :hit, %{plant: :plant})
    refute_received {:"$gen_cast", {:unit, {:fusion_loss, _}}}
    Fusion.charge(attacker, :mob, :hit, %{damage: 0})
    assert_received {:"$gen_cast", {:unit, {:fusion_loss, :mob}}}
  end
end
