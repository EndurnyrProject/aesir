defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.HatredTest do
  use ExUnit.Case, async: true

  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.Mmo.Skill.StarGladiator, as: SG
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgHate
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  test "a missing target and a non-hostile Novice are refused before assignment" do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    caster = PlayerState.new(%Character{id: 311, class: 4047, last_map: "prontera", hp: 100})
    novice = PlayerState.new(%Character{id: 312, class: 0, last_map: "prontera", hp: 40})

    assert {:error, :target_not_found} =
             SgHate.cast(caster, {:unit, {:player, 312}}, 1, SgHate.definition())

    :ok = UnitRegistry.register_player(novice, self())
    assert {:error, reason} = SgHate.cast(caster, {:unit, {:player, 312}}, 1, SgHate.definition())
    refute reason == :target_not_found
  end

  test "each slot requires the right size and a minimum maximum HP" do
    for {slot, size, minimum} <- [
          {:sun, :small, 1},
          {:moon, :medium, 6000},
          {:star, :large, 20_000}
        ] do
      target = %{class_id: 1002, size: size, max_hp: minimum}
      assert {:ok, saved} = SG.hate(%SG{}, slot, target)
      assert SG.hatred(saved, slot) == 1002

      for wrong <- [:small, :medium, :large] -- [size] do
        assert {:error, :ineligible} =
                 SG.hate(%SG{}, slot, %{target | size: wrong, max_hp: 50_000})
      end

      if minimum > 1 do
        assert {:error, :ineligible} = SG.hate(%SG{}, slot, %{target | max_hp: minimum - 1})
      end
    end
  end

  test "a job including Novice can occupy all three slots and never counts as empty" do
    target = %{class_id: 0, size: :medium, max_hp: 40}
    assert {:ok, sun} = SG.hate(%SG{}, :sun, target)
    assert {:ok, moon} = SG.hate(sun, :moon, target)
    assert {:ok, all} = SG.hate(moon, :star, target)
    assert %SG{hate_sun: 0, hate_moon: 0, hate_star: 0} = all
    assert {:error, :occupied} = SG.hate(all, :star, %{target | class_id: 1002})
  end
end
