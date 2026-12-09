defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.BlessingTest do
  use ExUnit.Case, async: true

  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Blessing

  defp entry(val1, val2),
    do: build(:status_entry, type: :sc_blessing, val1: val1, val2: val2)

  defp context, do: %{target: %{}}

  describe "modifiers/2 - normal blessing (val2 > 0)" do
    @tag game_mode: :renewal
    test "grants HIT equal to val1 * 2" do
      assert %{hit: 20} = Blessing.modifiers(entry(10, 10), context())
    end

    @tag game_mode: :renewal
    test "grants STR, INT, DEX each equal to val2" do
      assert %{str: 7, int: 7, dex: 7, hit: 20} = Blessing.modifiers(entry(10, 7), context())
    end

    @tag game_mode: :renewal
    test "HIT scales with val1, not val2" do
      assert %{hit: 10} = Blessing.modifiers(entry(5, 10), context())
    end

    @tag game_mode: :pre_renewal
    test "grants the same stats but no HIT in pre-renewal" do
      assert %{str: 7, int: 7, dex: 7, hit: 0} = Blessing.modifiers(entry(10, 7), context())
    end
  end

  describe "modifiers/2 - undead/demon (val2 = 0)" do
    @tag game_mode: :renewal
    test "still grants the full HIT bonus, which the hostile branch never halves" do
      assert Blessing.modifiers(entry(10, 0), context()).hit == 20
    end

    @tag game_mode: :pre_renewal
    test "grants no HIT at all in pre-renewal" do
      assert Blessing.modifiers(entry(10, 0), context()).hit == 0
    end
  end
end
