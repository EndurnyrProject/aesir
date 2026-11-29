defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.NenTest do
  use ExUnit.Case, async: true

  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Mechanics.MobFormulas.PreRenewal
  alias Aesir.ZoneServer.Mmo.Mechanics.MobFormulas.Renewal
  alias Aesir.ZoneServer.Mmo.MobManagement.Importer
  alias Aesir.ZoneServer.Mmo.StatusEntry

  test "nen_int_after_blessing_test: an undead Blessing halves STR with Nen and INT before it" do
    {:ok, form} =
      Importer.to_definition(%{
        "Id" => 1002,
        "AegisName" => "NEN_HOLDER",
        "Name" => "Nen Holder",
        "Str" => 11,
        "Int" => 11
      })

    state = build(:mob_state, mob_data: form)

    entries = [
      StatusEntry.new(:sc_nen, 5, 0, 0, 0, 0, 0),
      StatusEntry.new(:sc_blessing, 10, 0, 0, 0, 0, 0)
    ]

    for formulas <- [Renewal, PreRenewal] do
      base = formulas.base(state)
      state = %{state | base: base, calculated: base}
      result = formulas.recalculate(state, entries, formulas.expand_calc_flags(["Str", "Int"]))

      assert {result.str, result.int} == {8, 11}
    end
  end
end
