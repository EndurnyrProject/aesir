defmodule Aesir.ZoneServer.Mmo.Combat.DefPiercingTest do
  use ExUnit.Case, async: true

  import Mimic
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.ItemManagement.EquipScript

  setup :set_mimic_from_context
  setup {Aesir.TestEtsSetup, :setup_ets_tables}

  setup do
    attacker = build(:player_combatant, flat_atk: 200)
    attacker = put_in(attacker.combat_stats.physical_attack.status_atk, 0)
    target = build(:mob_combatant, class: :boss, def: 51, soft_def: 40)
    stub(:rand, :uniform, fn bound -> bound end)
    %{attacker: attacker, target: target}
  end

  test "a matching class pierces once, using the skill ratio or the rolled VIT defense", ctx do
    opts = [skill_id: 5, skill_ratio: 175]
    mods = %{{:def_ratio_atk_class, :boss} => 1, {:def_ratio_atk_class, :all} => 1}
    attacker = %{ctx.attacker | equip_modifiers: mods}

    # 350 + 51 * 175 / 200 in renewal; 350 * (51 + 40 + 3) / 100 in classic.
    expected = if GameMode.mode() == :renewal, do: 394, else: 329

    assert {:ok, %{damage: ^expected}} =
             DamageCalculator.calculate_damage(attacker, ctx.target, opts)
  end

  test "a left weapon transfers piercing to the primary hit, never both hands", ctx do
    program = [{:bonus, {:def_ratio_atk_class, :boss}, 1}]
    inputs = %{refine: 0, base_level: 10, job_level: 1}
    mods = EquipScript.eval(program, Map.put(inputs, :lr_flag, :weapon))
    assert mods == %{{:left_def_ratio_atk_class, :boss} => 1}

    for slot <- [:shield, :arrow] do
      assert EquipScript.eval(program, Map.put(inputs, :lr_flag, slot)) == %{}
    end

    dual = %{
      ctx.attacker
      | right_hand: build(:weapon_hand),
        left_hand: build(:weapon_hand, slot: :left_hand)
    }

    {right, left} = hands(dual, ctx.target)
    {pierced, ^left} = hands(%{dual | equip_modifiers: mods}, ctx.target)
    assert pierced > right

    left_only = %{dual | right_hand: nil}

    assert damage(%{left_only | equip_modifiers: mods}, ctx.target) >
             damage(left_only, ctx.target)

    normal = %{ctx.target | class: :normal}
    assert hands(%{dual | equip_modifiers: mods}, normal) == hands(dual, normal)
  end

  test "a replaced base pierces using the defenses left after percentage reductions", ctx do
    mods = %{{:def_ratio_atk_class, :all} => 1, {:ignore_def_class, :boss} => 50}
    attacker = %{ctx.attacker | equip_modifiers: mods}

    # 26 hard DEF and 20 VIT DEF remain. The skill takes 150% of the base.
    expected = if GameMode.mode() == :renewal, do: 319, else: 138
    assert damage(attacker, ctx.target, base_damage: 200, skill_ratio: 150) == expected
  end

  test "innately piercing skills do not stack with equipment and double the classic rate", ctx do
    attacker = %{ctx.attacker | equip_modifiers: %{{:def_ratio_atk_class, :all} => 1}}
    expected = if GameMode.mode() == :renewal, do: 225, else: 376

    assert damage(ctx.attacker, ctx.target, skill_id: 266) == expected
    assert damage(attacker, ctx.target, skill_id: 266) == expected
  end

  test "excluded skills and flat defense never use equipment piercing", ctx do
    attacker = %{ctx.attacker | equip_modifiers: %{{:def_ratio_atk_class, :all} => 1}}

    opts = [skill_id: 480, shield_base: 200]
    assert damage(attacker, ctx.target, opts) == damage(ctx.attacker, ctx.target, opts)

    assert DamageCalculator.calculate_damage_simple_defense(attacker, ctx.target, []) ==
             DamageCalculator.calculate_damage_simple_defense(ctx.attacker, ctx.target, [])
  end

  test "only renewal adds piercing on critical hits and hands that ignore defense", ctx do
    mods = %{{:def_ratio_atk_class, :all} => 1}
    attacker = %{ctx.attacker | equip_modifiers: mods}
    ignoring = %{attacker | equip_modifiers: Map.put(mods, {:ignore_def_class_flag, :boss}, 1)}

    {critical, ignored} = if GameMode.mode() == :renewal, do: {315, 225}, else: {200, 200}
    assert damage(attacker, ctx.target, force_crit: true) == critical
    assert damage(ignoring, ctx.target) == ignored

    assert {:ok, %{damage: 200}} =
             DamageCalculator.calculate_damage_ignoring_defense(attacker, ctx.target, [])
  end

  defp hands(attacker, target) do
    {:ok, right} = DamageCalculator.calculate_damage(attacker, target)

    {:ok, left} =
      DamageCalculator.calculate_secondary_hand_damage(attacker, target,
        left_components: right.left_components
      )

    {right.damage, left.damage}
  end

  defp damage(attacker, target, opts \\ []) do
    {:ok, hit} = DamageCalculator.calculate_damage(attacker, target, opts)
    hit.damage
  end
end
