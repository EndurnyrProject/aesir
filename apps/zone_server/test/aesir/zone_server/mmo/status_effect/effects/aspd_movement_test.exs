defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.AspdMovementTest do
  use ExUnit.Case, async: true

  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Efst
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects

  # {module, status id, expected modifier map for val1: 10, icon atom | nil}. The
  # attack speed potions pass the item value only in renewal.
  @aspd [
    {Effects.AspdPotion0, :sc_aspdpotion0, %{aspd: 10}, :atthaste_potion1},
    {Effects.AspdPotion1, :sc_aspdpotion1, %{aspd: 10}, :atthaste_potion2},
    {Effects.AspdPotion2, :sc_aspdpotion2, %{aspd: 10}, :atthaste_potion3},
    {Effects.AspdPotion3, :sc_aspdpotion3, %{aspd: 10}, :atthaste_infinity},
    {Effects.AtthasteCash, :sc_atthaste_cash, %{aspd_rate: 10}, :atthaste_cash},
    {Effects.Boost500, :sc_boost500, %{aspd_rate: 10}, :boost500},
    {Effects.ExtractSalamineJuice, :sc_extract_salamine_juice, %{aspd_rate: 10},
     :extract_salamine_juice},
    {Effects.SkfAspd, :sc_skf_aspd, %{aspd_rate: 10}, :skf_aspd}
  ]

  # Movement: movement_speed is a slow; SPEEDUP is a player bonus speed rate (positive =
  # faster); SLOWDOWN is slower => keeps val1 positive.
  @movement [
    {Effects.Speedup0, :sc_speedup0, %{speed_rate_bonus: 10}, :movhaste_horse},
    {Effects.Speedup1, :sc_speedup1, %{speed_rate_bonus: 10}, :movhaste_potion},
    {Effects.Slowdown, :sc_slowdown, %{movement_speed: 10}, nil}
  ]

  @all @aspd ++ @movement

  @aspd_potion_ids [:sc_aspdpotion0, :sc_aspdpotion1, :sc_aspdpotion2, :sc_aspdpotion3]

  # Classic reads the tier, 5 * (2 + tier) percent, whatever the item passes.
  @classic_potions [
    {Effects.AspdPotion0, :sc_aspdpotion0, %{aspd_rate: 10}},
    {Effects.AspdPotion1, :sc_aspdpotion1, %{aspd_rate: 15}},
    {Effects.AspdPotion2, :sc_aspdpotion2, %{aspd_rate: 20}},
    {Effects.AspdPotion3, :sc_aspdpotion3, %{aspd_rate: 25}}
  ]

  defp entry(type, val1), do: build(:status_entry, type: type, val1: val1)

  describe "modifiers/2" do
    for {module, type, map, _icon} <- @all do
      if type in @aspd_potion_ids, do: @tag(game_mode: :renewal)

      test "#{inspect(module)} emits #{inspect(map)} for val1: 10" do
        assert unquote(Macro.escape(map)) ==
                 unquote(module).modifiers(entry(unquote(type), 10), %{})
      end
    end

    for {module, type, map} <- @classic_potions do
      @tag game_mode: :pre_renewal
      test "#{inspect(module)} emits #{inspect(map)} in classic whatever val1 is" do
        for val1 <- [0, 10] do
          assert unquote(Macro.escape(map)) ==
                   unquote(module).modifiers(entry(unquote(type), val1), %{})
        end
      end
    end

    test "Slowdown emits movement_speed, Speedup emits a status bonus speed rate" do
      assert %{movement_speed: 100} == Effects.Slowdown.modifiers(entry(:sc_slowdown, 100), %{})
      assert %{speed_rate_bonus: 25} == Effects.Speedup0.modifiers(entry(:sc_speedup0, 25), %{})
      assert %{speed_rate_bonus: 50} == Effects.Speedup1.modifiers(entry(:sc_speedup1, 50), %{})
    end
  end

  describe "metadata" do
    for {module, type, _map, icon} <- @all do
      test "#{inspect(module)} has id #{type} and icon resolves via Efst" do
        meta = unquote(module).metadata()
        assert meta.id == unquote(type)
        assert meta.icon == unquote(icon)

        if unquote(icon), do: assert(is_integer(Efst.id(unquote(icon))))
      end
    end

    test "Slowdown is a debuff, all others buffs" do
      assert :debuff in Effects.Slowdown.metadata().properties

      for {module, _type, _map, _icon} <- @all -- [List.last(@movement)] do
        assert :buff in module.metadata().properties
      end
    end
  end

  test "all modules are registered" do
    registered = Effects.all()

    for {module, _type, _map, _icon} <- @all do
      assert module in registered
    end
  end
end
