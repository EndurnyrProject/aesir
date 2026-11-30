defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.DirectMagicTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.Net.SkillDamage
  alias Aesir.ZoneServer.Mmo.Skills.Ninja.NjHuujin
  alias Aesir.ZoneServer.Mmo.Skills.Ninja.NjHyousensou
  alias Aesir.ZoneServer.Mmo.Skills.Ninja.NjKouenka
  alias Aesir.ZoneServer.Mmo.Skills.Shared.BoltEcho
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :set_mimic_from_context

  setup do
    caster =
      build(:player_state,
        stats: %{combat_stats: %CombatStats{matk: 1_000}, derived_stats: %{aspd: 200}}
      )

    :ok = UnitRegistry.register_unit(:player, caster.character_id, PlayerState, caster, self())

    mob =
      build(:mob_state,
        instance_id: System.unique_integer([:positive]),
        x: caster.x + 9,
        y: caster.y
      )

    mob = %{mob | calculated: %{mob.calculated | mdef: 0, mdef2: 0}}
    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())

    test = self()

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(test, packet)
      :ok
    end)

    {:ok, caster: caster, target: {:mob, mob.instance_id}}
  end

  test "Crimson Fire Petal deals 90% per division without a Double Casting echo", ctx do
    :ok =
      StatusStorage.apply_status(:player, ctx.caster.character_id, :sc_doublecast,
        state: %{chance: 100}
      )

    assert_strike(ctx, NjKouenka, 1, 900, 1)
    assert_strike(ctx, NjKouenka, 10, 9_000, 10)
    refute_receive {:skill, {:deferred, BoltEcho, _payload}}
  end

  test "Spear of Ice uses the renewal bonus even when the held water does not slow the caster",
       ctx do
    {dry, wet} =
      case GameMode.mode() do
        :renewal -> {8_400, 10_800}
        :pre_renewal -> {12_000, 12_000}
      end

    assert_strike(ctx, NjHyousensou, 10, dry, 12)

    :ok =
      StatusStorage.apply_status(:player, ctx.caster.character_id, :sc_suiton, val2: 0, val3: 0)

    assert_strike(ctx, NjHyousensou, 10, wet, 12)
  end

  test "Wind Blade uses its mode's ratio and division count without a Double Casting echo", ctx do
    :ok =
      StatusStorage.apply_status(:player, ctx.caster.character_id, :sc_doublecast,
        state: %{chance: 100}
      )

    {first, last} =
      case GameMode.mode() do
        :renewal -> {1_500, 9_000}
        :pre_renewal -> {1_000, 6_000}
      end

    assert_strike(ctx, NjHuujin, 1, first, 1)
    assert_strike(ctx, NjHuujin, 10, last, 6)
    refute_receive {:skill, {:deferred, BoltEcho, _payload}}
  end

  defp assert_strike(%{caster: caster, target: {:mob, id} = ref}, spell, level, damage, divisions) do
    assert {:ok, ^caster} = spell.cast(caster, {:unit, ref}, level, spell.definition())
    assert_received %SkillDamage{target_id: ^id, damage: ^damage, div: ^divisions}
  end
end
