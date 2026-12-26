defmodule Aesir.ZoneServer.Unit.Homunculus.SwingReactionsTest do
  @moduledoc """
  A Homunculus's normal attack meets its target's swing reactions as any other
  unit's does, before its hit is rolled.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.DamageDealt
  alias Aesir.ZoneServer.Mmo.Combat.AutoAttack
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @gid 9_803
  @owner 9_801
  @mob 9_804

  setup :set_mimic_from_context
  setup :setup_ets_tables
  setup :disable_delay

  setup do
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)
    stub(DamageCalculator, :calculate_damage, fn _, _, _ -> damage(20) end)
    stub(DamageCalculator, :calculate_damage, fn _, _ -> damage(20) end)

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(self(), packet)
      :ok
    end)

    owner =
      build(:player_state, character_id: @owner, stats: %{combat_stats: %CombatStats{}})

    :ok = UnitRegistry.register_unit(:player, @owner, PlayerState, owner, self())

    mob = %{build(:mob_state, instance_id: @mob, x: 101, y: 100) | dir: 2}
    :ok = UnitRegistry.register_unit(:mob, @mob, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, @mob, mob.x, mob.y, mob.map_name)
    :ok
  end

  test "Auto Counter answers it, ranged or not, with a strike at the Homunculus" do
    :ok = Interpreter.apply_status(:mob, @mob, :sc_auto_counter, val1: 5, duration: 5_000)

    assert :intercepted = swing(homunculus(attack_range: 9))
    refute StatusStorage.has_status?(:mob, @mob, :sc_auto_counter)
    assert_received %DamageDealt{src_id: @gid, target_id: @mob, damage: 0, dmg_speed: 1}

    assert_received {:"$gen_cast",
                     {:homunculus, {:apply_damage, @gid, 20, %{skill_id: 61}, {:mob, @mob}}}}

    refute_received {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}
  end

  test "Poison React turns on a Poison Homunculus" do
    :ok = Interpreter.apply_status(:mob, @mob, :sc_poisonreact, val1: 5, duration: 5_000)

    assert :ok = swing(homunculus())
    refute_received {:attack_intent, _target}

    assert :intercepted = swing(homunculus(element: {:poison, 1}))
    assert_received {:attack_intent, {:homunculus, @gid}}
    refute_received %DamageDealt{dmg_speed: 1}
  end

  test "Root catches it within two cells only" do
    :ok = Interpreter.apply_status(:mob, @mob, :sc_bladestop_wait, val1: 5, duration: 5_000)

    assert :ok = swing(homunculus(x: 98, attack_range: 3))
    assert StatusStorage.has_status?(:mob, @mob, :sc_bladestop_wait)

    assert :intercepted = swing(homunculus(x: 99, attack_range: 3))
    assert_received %DamageDealt{src_id: @gid, target_id: @mob, damage: 0, dmg_speed: 1}

    assert %{state: %{root_level: 5, peer: {:mob, @mob}}} =
             StatusStorage.get_status(:homunculus, @gid, :sc_bladestop)
  end

  defp swing(homunculus), do: AutoAttack.execute_homunculus_attack(homunculus, {:mob, @mob})

  defp homunculus(attrs \\ []) do
    homunculus =
      build(
        :homunculus_state,
        Keyword.merge(
          [
            world_gid: @gid,
            owner_character_id: @owner,
            owner_session_pid: self(),
            lifecycle: :active,
            hp: 1_000,
            max_hp: 1_000,
            map_name: "prontera",
            x: 100,
            y: 100
          ],
          attrs
        )
      )

    :ok = UnitRegistry.register_unit(:homunculus, @gid, HomunculusState, homunculus, self())
    :ok = SpatialIndex.add_unit(:homunculus, @gid, homunculus.x, homunculus.y, "prontera")
    homunculus
  end

  defp damage(amount), do: {:ok, %{damage: amount, is_critical: false}}
end
