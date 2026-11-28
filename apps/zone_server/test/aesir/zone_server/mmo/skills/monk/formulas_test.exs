defmodule Aesir.ZoneServer.Mmo.Skills.Monk.FormulasTest do
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.Mmo.Skills.Monk.Formulas

  @tag game_mode: :renewal
  test "Trifecta has the Renewal 30 percent activation chance at every level" do
    assert Formulas.trifecta_activation_rate(1) == 30
    assert Formulas.trifecta_activation_rate(5) == 30
    assert Formulas.trifecta_activation_rate(10) == 30
  end

  @tag game_mode: :renewal
  test "shared weapon ratios retain Renewal base-ratio and level arithmetic" do
    assert Formulas.trifecta_ratio(1) == 120
    assert Formulas.trifecta_ratio(5) == 200
    assert Formulas.trifecta_ratio(10) == 300

    assert {:running, level_one} = Formulas.quadruple_ratio(1, false)
    assert level_one.(100) == 300
    assert {:running, knuckle} = Formulas.quadruple_ratio(3, true)
    assert knuckle.(100) == 800
    assert {:running, level_five} = Formulas.quadruple_ratio(5, false)
    assert level_five.(100) == 500

    assert Formulas.thrust_ratio(1, 0) == 600
    assert Formulas.thrust_ratio(3, 47) == 747
    assert Formulas.thrust_ratio(5, 99) == 899

    assert Formulas.occult_ratio(1, false) == 100
    assert Formulas.occult_ratio(3, true) == 450
    assert Formulas.occult_ratio(5, false) == 500

    assert Formulas.throw_spirit_sphere_ratio(1, false) == 800
    assert Formulas.throw_spirit_sphere_ratio(3, true) == 1_800
    assert Formulas.throw_spirit_sphere_ratio(5, false) == 1_600
  end

  @tag game_mode: :renewal
  test "hit-count helpers retain the local default one-sphere multi-hit throw" do
    assert Formulas.trifecta_hit_count() == -3
    assert Formulas.quadruple_hit_count(false) == -4
    assert Formulas.quadruple_hit_count(true) == -6
    assert Formulas.thrust_hit_count() == 1

    assert Formulas.throw_spirit_sphere_cost() == 1
    assert Formulas.throw_spirit_sphere_hit_count() == -5
  end

  test "passive and spirit helpers preserve Renewal integer arithmetic" do
    assert Formulas.iron_fists_attack_bonus(1) == 3
    assert Formulas.iron_fists_attack_bonus(10) == 30

    assert Formulas.dodge_flee_bonus(1) == 1
    assert Formulas.dodge_flee_bonus(3) == 4
    assert Formulas.dodge_flee_bonus(10) == 15

    assert Formulas.spiritual_cadence_regeneration(1, 499, 499) == {4, 2}
    assert Formulas.spiritual_cadence_regeneration(3, 1_234, 2_345) == {19, 20}
    assert Formulas.spiritual_cadence_regeneration(5, 10_000, 10_000) == {120, 110}

    assert Formulas.spirit_sphere_duration() == 600_000
    assert Formulas.absorb_player_sphere_sp(3) == 21
    assert Formulas.absorb_mob_sp(99) == 198
    assert Formulas.absorb_mob_activation_rate() == 20
  end

  test "Fury and Mental Strength keep their exact status modifiers" do
    assert Formulas.fury_critical_bonus(1) == 100
    assert Formulas.fury_critical_bonus(3) == 150
    assert Formulas.fury_critical_bonus(5) == 200
    assert Formulas.fury_regeneration_tick_multiplier() == 2

    assert Formulas.mental_strength_damage(0) == 1
    assert Formulas.mental_strength_damage(9) == 1
    assert Formulas.mental_strength_damage(20) == 2
    assert Formulas.mental_strength_damage(99) == 9
    assert Formulas.mental_strength_walk_speed() == 200
    assert Formulas.mental_strength_aspd_penalty_rate() == 250
  end

  @tag game_mode: :renewal
  test "Root and Asura preserve their Renewal bonuses, costs, and cap order" do
    assert Formulas.root_duration(false, 5) == 10_000
    assert Formulas.root_duration(true, 5) == 2_000

    assert Formulas.asura_sphere_cost(:normal, 0) == 5
    assert Formulas.asura_sphere_cost(:root, 0) == 4
    assert Formulas.asura_sphere_cost(:combo, 0) == 1
    assert Formulas.asura_sphere_cost(:combo, 1) == 1
    assert Formulas.asura_sphere_cost(:combo, 5) == 5

    assert %{skill_ratio: {:running, empty}, bonus_atk: 400} =
             Formulas.asura_damage_components(1, 0)

    assert empty.(100) == 800

    assert %{skill_ratio: {:running, partial}, bonus_atk: 700} =
             Formulas.asura_damage_components(3, 123)

    assert partial.(100) == 2_030

    assert %{skill_ratio: {:running, capped}, bonus_atk: 1_000} =
             Formulas.asura_damage_components(5, 60_000)

    assert capped.(100) == 500_000

    assert Formulas.asura_recovery_duration() == 3_000
  end

  @tag game_mode: :renewal
  test "Snap and Ki Explosion expose their Renewal resource and area constants" do
    assert Formulas.snap_range() == 18
    assert Formulas.snap_sp_cost() == 14
    assert Formulas.snap_sphere_cost(false) == 1
    assert Formulas.snap_sphere_cost(true) == 0

    assert Formulas.ki_explosion_ratio() == 800
    assert Formulas.ki_explosion_hp_cost() == 200
    assert Formulas.ki_explosion_sp_cost() == 40
    assert Formulas.ki_explosion_stun_rate() == 70
    assert Formulas.ki_explosion_stun_duration() == 4_500
  end

  test "Occult and Throw Spirit Sphere retain their level cost and delay tables" do
    assert Formulas.occult_sp_cost(1) == 10
    assert Formulas.occult_sp_cost(3) == 17
    assert Formulas.occult_sp_cost(5) == 20

    assert Formulas.throw_spirit_sphere_sp_cost(1) == 12
    assert Formulas.throw_spirit_sphere_sp_cost(3) == 20
    assert Formulas.throw_spirit_sphere_sp_cost(5) == 28
    assert Formulas.throw_spirit_sphere_walk_delay(1) == 0
    assert Formulas.throw_spirit_sphere_walk_delay(3) == 400
    assert Formulas.throw_spirit_sphere_walk_delay(5) == 800
  end

  test "combo and Asura level tables retain their source arithmetic" do
    assert Formulas.asura_sp_cost() == 1
  end

  test "fixed profiles cover the remaining scoped Monk skill costs and timings" do
    assert Formulas.occult_timing() == %{
             cast_time: 500,
             fixed_cast_time: 500,
             after_cast_delay: 500
           }

    assert Formulas.throw_spirit_sphere_timing() == %{
             cast_time: 500,
             fixed_cast_time: 500,
             after_cast_delay: 500,
             cooldown: 1_000
           }

    assert Formulas.root_profile() == %{
             sp_cost: 10,
             sphere_cost: 1,
             after_cast_delay: 500,
             cooldown: 3_000
           }
  end

  @tag game_mode: :pre_renewal
  test "classic Trifecta chance falls one point per level" do
    assert Formulas.trifecta_activation_rate(1) == 29
    assert Formulas.trifecta_activation_rate(10) == 20
  end

  @tag game_mode: :pre_renewal
  test "classic weapon ratios use the source's flat tables" do
    assert Formulas.trifecta_ratio(5) == 200
    assert Formulas.quadruple_ratio(3, false) == 300
    assert Formulas.quadruple_ratio(3, true) == 300
    assert Formulas.quadruple_hit_count(true) == -4
    assert Formulas.thrust_ratio(3, 47) == 420
    assert Formulas.occult_ratio(3, true) == 325
    assert Formulas.occult_ratio(5, false) == 475
    assert Formulas.throw_spirit_sphere_ratio(1, true) == 150
    assert Formulas.throw_spirit_sphere_ratio(5, false) == 350
  end

  @tag game_mode: :pre_renewal
  test "classic Root holds by level, ignores bosses, and Asura costs four spheres after Thrust" do
    assert Formulas.root_duration(false, 1) == 20_000
    assert Formulas.root_duration(false, 5) == 60_000
    assert Formulas.root_duration(true, 5) == 60_000
    assert Formulas.asura_sphere_cost(:combo, 0) == 4
    assert Formulas.asura_sphere_cost(:combo, 5) == 4
    assert Formulas.asura_recovery_duration() == 300_000

    assert %{skill_ratio: {:running, ratio}, bonus_atk: 700} =
             Formulas.asura_damage_components(3, 123)

    assert ratio.(100) == 2_030
  end

  @tag game_mode: :pre_renewal
  test "classic Ki Explosion costs and stuns per the source" do
    assert Formulas.ki_explosion_ratio() == 300
    assert Formulas.ki_explosion_hp_cost() == 10
    assert Formulas.ki_explosion_sp_cost() == 20
    assert Formulas.ki_explosion_stun_duration() == 5_000
    assert Formulas.ki_explosion_stun_rate() == 70
  end

  test "an Asura off Chain Crush spends every held sphere, at least one" do
    assert Formulas.asura_sphere_cost(:chain_crush_combo, 0) == 1
    assert Formulas.asura_sphere_cost(:chain_crush_combo, 3) == 3
  end

  test "Asura doubles its ratio before the cap only in renewal and above five recorded spheres" do
    doubled = mode_value(2_030 * 2, 2_030)

    assert %{skill_ratio: {:running, six}, bonus_atk: 700} =
             Formulas.asura_damage_components(3, 123, 6)

    assert six.(100) == doubled

    assert %{skill_ratio: {:running, five}, bonus_atk: 700} =
             Formulas.asura_damage_components(3, 123, 5)

    assert five.(100) == 2_030

    assert {:running, capped} = Formulas.asura_damage_components(5, 30_000, 6).skill_ratio
    assert capped.(100) == mode_value(500_000, 300_800)
  end

  @tag game_mode: :renewal
  test "renewal Quadruple Blow doubles the status ratio adds with a knuckle" do
    # (130 + 150 + 50 * 3), doubled with a knuckle
    assert {:running, knuckle} = Formulas.quadruple_ratio(3, true)
    assert knuckle.(130) == 860
    assert {:running, bare} = Formulas.quadruple_ratio(3, false)
    assert bare.(130) == 430
  end

  test "Asura doubles the status ratio adds in renewal above five spheres" do
    # (150 + 700 + 10 * 123), doubled only in renewal
    assert {:running, ratio} = Formulas.asura_damage_components(3, 123, 6).skill_ratio
    assert ratio.(150) == mode_value(4_160, 2_080)
  end

  test "Asura caps the running ratio after the status ratio adds join" do
    # 100 + 700 + 499_000 stays under the cap; 400 + 700 + 499_000 is capped
    assert {:running, ratio} = Formulas.asura_damage_components(5, 49_900).skill_ratio
    assert ratio.(100) == 499_800
    assert ratio.(400) == 500_000
  end

  defp mode_value(renewal, pre_renewal),
    do: %{renewal: renewal, pre_renewal: pre_renewal}[Aesir.Commons.GameMode.mode()]
end
