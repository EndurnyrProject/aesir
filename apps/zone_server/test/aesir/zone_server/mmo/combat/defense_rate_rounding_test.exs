defmodule Aesir.ZoneServer.Mmo.Combat.DefenseRateRoundingTest do
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.Mmo.Combat.DamageInputs
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Modifiers
  alias Aesir.ZoneServer.Unit.Stats.CombatStats

  alias Aesir.ZoneServer.Mmo.StatusEffect.Defense

  test "stone and freeze each halve odd hard defense, rounding down" do
    for mode <- [:pre_renewal, :renewal], status <- [:sc_stone, :sc_freeze] do
      assert Defense.calculate(:def, 101, %{status => %{type: status}}, %{
               unit_type: :player,
               mode: mode,
               vit: 1
             }) == 50
    end
  end

  test "steel body and berserk set defense before later rates" do
    entries = %{sc_steelbody: %{}, sc_incdefrate: %{val1: 25}}
    context = %{unit_type: :player, mode: :pre_renewal, vit: 1}
    assert Defense.calculate(:def, 101, entries, context) == 90
    entries = Map.put(entries, :sc_berserk, %{})
    assert Defense.calculate(:def, 101, entries, context) == 0
    assert Defense.calculate(:def2, 101, entries, context) == 0
  end

  test "MDEF's rate uses the same shape" do
    stats = %Stats{
      combat_stats: %CombatStats{mdef: 101, soft_mdef: 0},
      modifiers: %Modifiers{status_effects: %{mdef_rate: -25}}
    }

    assert DamageInputs.status_window_magic_defense(stats) == {76, 0}
  end
end
