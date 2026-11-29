defmodule Aesir.ZoneServer.Mmo.Combat.DamageCalculatorTest do
  @moduledoc """
  Tests for the unified damage calculation system.
  """

  use ExUnit.Case, async: true
  use Mimic

  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.CombatTestHelper
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.DamageInputs
  alias Aesir.ZoneServer.Mmo.Combat.ElementModifiers
  alias Aesir.ZoneServer.Mmo.Combat.EquipmentBonuses
  alias Aesir.ZoneServer.Mmo.Combat.MagicDamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.RaceModifiers
  alias Aesir.ZoneServer.Mmo.Combat.SizeModifiers
  alias Aesir.ZoneServer.Mmo.Skills.Gunslinger.GsDesperado
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Mob.Stats, as: MobStats
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @boss_mob [
    unit_id: 2999,
    base_level: 30,
    str: 80,
    agi: 25,
    vit: 100,
    int: 40,
    dex: 50,
    luk: 10,
    element: :dark,
    race: :demon,
    size: :large,
    class: :boss,
    atk: 200,
    def: 50
  ]

  @element_status_keys [
    water: :subele_water,
    earth: :subele_earth,
    fire: :subele_fire,
    wind: :subele_wind
  ]

  @weapon_types [
    :fist,
    :dagger,
    :one_handed_sword,
    :two_handed_sword,
    :one_handed_spear,
    :two_handed_spear,
    :one_handed_axe,
    :two_handed_axe,
    :mace,
    :two_handed_mace,
    :staff,
    :two_handed_staff,
    :bow,
    :musical,
    :whip,
    :book,
    :katar,
    :knuckle,
    :revolver,
    :rifle,
    :gatling,
    :shotgun,
    :grenade,
    :huuma
  ]

  setup :set_mimic_from_context
  setup :verify_on_exit!

  test "forced critical can retain normal weapon variance" do
    CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.0 end)
    stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
    stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)
    attacker = player_with_weapon(200)
    defender = build(:mob_combatant, def: 0, soft_def: 0, element: :neutral)

    :rand.seed(:exsss, {11, 12, 13})

    assert {:ok, maximum} =
             DamageCalculator.calculate_damage(attacker, defender, force_crit: true)

    :rand.seed(:exsss, {11, 12, 13})

    assert {:ok, varied} =
             DamageCalculator.calculate_damage(attacker, defender,
               force_crit: true,
               critical_max_weapon: false
             )

    assert maximum.is_critical
    assert varied.is_critical
    assert varied.damage < maximum.damage
  end

  test "Homunculus normal weapon rolls exclude the upper endpoint and add status ATK once" do
    attacker =
      build(:mob_combatant,
        unit_id: 3001,
        unit_type: :homunculus,
        combat_stats: %CombatStats{atk: 111, atk_min: 14, atk_max: 15}
      )

    :rand.seed(:exsss, {17, 19, 23})

    for _ <- 1..32 do
      assert {:ok, 125} = DamageCalculator.calculate_base_attack(attacker)
    end

    equal = put_in(attacker.combat_stats.atk_max, 14)
    seed = :rand.export_seed()
    assert {:ok, 125} = DamageCalculator.calculate_base_attack(equal)
    assert :rand.export_seed() == seed
    assert {:ok, 400} = DamageCalculator.calculate_base_attack(attacker, base_damage: 400)
    assert :rand.export_seed() == seed
  end

  test "player fixtures carry explicit attack components instead of an aggregate compatibility shape" do
    attacker = build(:player_combatant, flat_atk: 6, passive_atk: 4)
    status = mode_value(10, 7)

    assert %{status_atk: ^status, flat_atk: 6, mastery_atk: 4, str: 5, dex: 5} =
             attacker.combat_stats.physical_attack

    expected = mode_value(30, 17)
    assert {:ok, ^expected} = DamageCalculator.calculate_base_attack(attacker)

    assert {:ok, ^expected} =
             DamageCalculator.calculate_base_attack(put_in(attacker.combat_stats.atk, 9_999))
  end

  test "weight ATK adds to weapon equipment ATK but not shield-based hits" do
    attacker = build(:player_combatant, flat_atk: 20)

    normal = DamageInputs.player_attack_parts(attacker, [], :primary, false)
    weighted = DamageInputs.player_attack_parts(attacker, [weight_atk: 15], :primary, false)

    shield =
      DamageInputs.player_attack_parts(
        attacker,
        [shield_base: 40, weight_atk: 15],
        :primary,
        false
      )

    assert weighted.flat_atk == normal.flat_atk + 15
    assert shield.flat_atk == 0
  end

  describe "calculate_damage/2" do
    test "ignore_size bypasses a spear's small-target penalty for this hit" do
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.0 end)
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)
      stub(SizeModifiers, :get_modifier, fn :one_handed_spear, :small, _ -> 75 end)

      attacker = player_with_weapon(200)

      attacker = %{
        attacker
        | weapon: %{attacker.weapon | type: :one_handed_spear},
          right_hand: %{attacker.right_hand | subtype: :one_handed_spear}
      }

      defender =
        build(:mob_combatant,
          size: :small,
          def: 0,
          soft_def: 0,
          element: :neutral
        )

      :rand.seed(:exsss, {11, 12, 13})
      {:ok, reduced} = DamageCalculator.calculate_damage(attacker, defender, skip_crit: true)
      :rand.seed(:exsss, {11, 12, 13})

      {:ok, full} =
        DamageCalculator.calculate_damage(attacker, defender, skip_crit: true, ignore_size: true)

      assert full.damage > reduced.damage
    end

    test "post-defense ATK excludes listed skills without blocking other skills" do
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.0 end)
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)

      stub(ModifierCalculator, :get_battle_modifiers, fn
        :player, 1001 -> %{post_defense_atk: 50, post_defense_atk_excludes: [397]}
        _, _ -> %{}
      end)

      attacker = build(:player_combatant, str: 70, luk: 1)
      defender = build(:mob_combatant, def: 0, soft_def: 0, element: :neutral)

      :rand.seed(:exsss, {11, 12, 13})

      {:ok, boosted} =
        DamageCalculator.calculate_damage(attacker, defender, skill_id: 56, skip_crit: true)

      :rand.seed(:exsss, {11, 12, 13})

      {:ok, excluded} =
        DamageCalculator.calculate_damage(attacker, defender, skill_id: 397, skip_crit: true)

      assert boosted.damage == excluded.damage + 50
    end

    test "CRate strengthens Renewal critical damage and is inert in classic player damage" do
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.0 end)
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(RaceModifiers, :player_race, fn -> :human end)
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)

      defender = build(:mob_combatant)

      # Both hits are forced criticals, isolating the crate factor (1.4 vs 1.4+0.01*50).
      base = build(:player_combatant, luk: 400, str: 60, base_level: 90)
      no_crate = put_in(base.combat_stats.crate, 0)
      high_crate = put_in(base.combat_stats.crate, 50)

      :rand.seed(:exsss, {7, 8, 9})
      {:ok, low} = DamageCalculator.calculate_damage(no_crate, defender, force_crit: true)

      :rand.seed(:exsss, {7, 8, 9})
      {:ok, high} = DamageCalculator.calculate_damage(high_crate, defender, force_crit: true)

      assert low.is_critical
      assert high.is_critical

      if GameMode.mode() == :renewal do
        assert high.damage > low.damage
      else
        assert high.damage == low.damage
      end
    end

    test "applies element modifiers" do
      CombatTestHelper.stub_element_coefficient(fn
        # Fire strong vs Earth
        :fire, :earth, _, _ -> 1.5
        # Default neutral modifier
        _, _, _, _ -> 1.0
      end)

      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(RaceModifiers, :player_race, fn -> :human end)

      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)

      # Fire weapon vs Earth element mob
      attacker = build(:player_combatant, weapon_element: :fire)
      defender = build(:mob_combatant, element: {:earth, 1})

      # Calculate damage with neutral weapon for comparison
      neutral_attacker = build(:player_combatant, weapon_element: :neutral)

      assert {:ok, fire_result} = DamageCalculator.calculate_damage(attacker, defender)
      assert {:ok, neutral_result} = DamageCalculator.calculate_damage(neutral_attacker, defender)

      # Fire weapon should do more damage than neutral against Earth
      assert fire_result.damage >= neutral_result.damage
    end

    test "returns error for unknown unit type" do
      unknown_attacker = build(:player_combatant, unit_type: :skill_unit)
      defender = build(:mob_combatant)

      assert {:error, :unknown_unit_type} =
               DamageCalculator.calculate_damage(unknown_attacker, defender)
    end
  end

  describe "calculate_damage/2 attack element resolution" do
    setup do
      CombatTestHelper.stub_element_coefficient(fn attack_element, _, _, _ ->
        send(self(), {:attack_element, attack_element})
        1.0
      end)

      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(RaceModifiers, :player_race, fn -> :human end)

      :ok
    end

    test "sc_watk_element overrides the weapon element when present" do
      stub(ModifierCalculator, :get_battle_modifiers, fn
        :player, 1001 -> %{attack_element: :fire}
        _, _ -> %{}
      end)

      attacker = build(:player_combatant, weapon_element: :neutral)
      defender = build(:mob_combatant, element: {:earth, 1})

      assert {:ok, _} = DamageCalculator.calculate_damage(attacker, defender)
      assert_received {:attack_element, :fire}
    end

    test "sc_watk_element beats the arrow weapon.element when both are set" do
      stub(ModifierCalculator, :get_battle_modifiers, fn
        :player, 1001 -> %{attack_element: :water}
        _, _ -> %{}
      end)

      attacker = build(:player_combatant, weapon_element: :fire)
      defender = build(:mob_combatant, element: {:earth, 1})

      assert {:ok, _} = DamageCalculator.calculate_damage(attacker, defender)
      assert_received {:attack_element, :water}
    end

    test "falls back to the weapon element when no attack_element modifier" do
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)

      attacker = build(:player_combatant, weapon_element: :water)
      defender = build(:mob_combatant, element: {:earth, 1})

      assert {:ok, _} = DamageCalculator.calculate_damage(attacker, defender)
      assert_received {:attack_element, :water}
    end

    test "an :element opt overrides both the weapon element and sc_watk_element" do
      stub(ModifierCalculator, :get_battle_modifiers, fn
        :player, 1001 -> %{attack_element: :water}
        _, _ -> %{}
      end)

      attacker = build(:player_combatant, weapon_element: :fire)
      defender = build(:mob_combatant, element: {:earth, 1})

      assert {:ok, _} = DamageCalculator.calculate_damage(attacker, defender, element: :poison)
      assert_received {:attack_element, :poison}
    end
  end

  describe "calculate_base_attack/2 base damage override" do
    test "replaces only the rolled base attack" do
      attacker = build(:mob_combatant, atk: 999, str: 99, base_level: 99)

      assert {:ok, 400} = DamageCalculator.calculate_base_attack(attacker, base_damage: 400)
    end

    test "Fleet's Homunculus atk_rate changes the normal base-damage pipeline" do
      CombatTestHelper.stub_element_coefficient(fn :fire, :neutral, 1, _bonuses -> 1.5 end)
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(RaceModifiers, :player_race, fn -> :human end)

      homunculus_id = 30_001

      on_exit(fn ->
        StatusStorage.clear_unit_statuses(:homunculus, homunculus_id)
        UnitRegistry.unregister_unit(:homunculus, homunculus_id)
      end)

      UnitRegistry.register_unit(
        :homunculus,
        homunculus_id,
        HomunculusState,
        build(:homunculus_state,
          id: 30_001,
          owner_character_id: 30_002,
          class_id: 6003,
          name: "Fleet test",
          world_gid: homunculus_id
        ),
        self()
      )

      attacker =
        build(:mob_combatant,
          atk: 999,
          str: 99,
          base_level: 99,
          unit_type: :homunculus,
          unit_id: homunculus_id
        )

      defender =
        build(:player_combatant, vit: 40, base_level: 10, element: {:neutral, 1})
        |> put_in([Access.key(:combat_stats), Access.key(:def)], 20)

      opts = [base_damage: 400, skill_ratio: 200, element: :fire, skip_crit: true]
      # A Homunculus basic attack takes no attribute step (attack_attr_none).
      baseline = if GameMode.mode() == :renewal, do: 739, else: 608
      # Renewal adds Fleet's 25 to the 200 ratio (225%); classic multiplies after it.
      boosted = if GameMode.mode() == :renewal, do: 835, else: 768

      assert {:ok, %{damage: ^baseline, is_critical: false}} =
               DamageCalculator.calculate_damage(attacker, defender, opts)

      :ok = StatusStorage.apply_status(:homunculus, homunculus_id, :sc_fleet, val2: 0, val3: 25)
      assert %{atk_rate: 25} = ModifierCalculator.get_all_modifiers(:homunculus, homunculus_id)

      assert {:ok, %{damage: ^boosted, is_critical: false}} =
               DamageCalculator.calculate_damage(attacker, defender, opts)
    end

    test "an attack with nothing before DEF skips DEF and its minimum of 1" do
      attacker = build(:mob_combatant, atk: 500)

      defender = build(:mob_combatant, vit: 40, element: {:neutral, 1})

      assert {:ok, %{damage: 0}} =
               DamageCalculator.calculate_damage(attacker, defender,
                 base_damage: 0,
                 element: :neutral,
                 skip_crit: true
               )
    end

    test "rejects negative and non-integer overrides" do
      attacker = build(:mob_combatant)

      assert {:error, :invalid_base_damage} =
               DamageCalculator.calculate_base_attack(attacker, base_damage: -1)

      assert {:error, :invalid_base_damage} =
               DamageCalculator.calculate_base_attack(attacker, base_damage: 1.5)
    end

    test "ordinary base attacks remain unit-specific" do
      attacker = build(:mob_combatant, atk: 0, str: 10, base_level: 5)

      # Renewal adds STR 10 + level 5; classic has no status ATK and rolls 0..0.
      expected = mode_value(15, 0)
      assert {:ok, ^expected} = DamageCalculator.calculate_base_attack(attacker)
    end
  end

  describe "calculate_base_attack/1" do
    test "calculates player base attack correctly" do
      player =
        build(:player_combatant,
          str: 20,
          dex: 15,
          luk: 10,
          base_level: 20
        )

      assert {:ok, base_atk} = DamageCalculator.calculate_base_attack(player)

      assert base_atk == mode_value(62, 29)
    end

    test "calculates mob base attack with mode-specific weapon bounds and status ATK" do
      mob = build(:mob_combatant, atk: 100, atk2: 120, str: 10, base_level: 5)

      # Run multiple times to test variance
      results =
        for _ <- 1..50 do
          {:ok, atk} = DamageCalculator.calculate_base_attack(mob)
          atk
        end

      # Renewal: [80, 119] + STR 10 + level 5; classic: Attack..Attack2-1, no status ATK.
      {minimum, maximum} = mode_value({95, 134}, {100, 119})
      assert Enum.all?(results, fn atk -> atk >= minimum and atk <= maximum end)

      # Should have some variance (not all the same)
      unique_results = Enum.uniq(results)
      assert length(unique_results) > 1
    end

    test "returns error for unknown unit type" do
      unknown = build(:player_combatant, unit_type: :skill_unit)

      assert {:error, :unknown_unit_type} = DamageCalculator.calculate_base_attack(unknown)
    end
  end

  describe "calculate_base_attack/2 shield damage base" do
    test "player shield base is stat batk + 4*refine + weight/10" do
      # Status ATK is 10 in Renewal and 11 in classic; the shield contributes 50.
      player =
        build(:player_combatant, str: 10, dex: 0, luk: 0, base_level: 0)

      shield_base = 4 * 5 + div(300, 10)

      expected = mode_value(60, 61)

      assert {:ok, ^expected} =
               DamageCalculator.calculate_base_attack(player, shield_base: shield_base)
    end

    @tag game_mode: :pre_renewal
    test "classic shield base that DEF takes to nothing skips the post-defense minimum" do
      player = build(:player_combatant, str: 10)

      # DEF 98 keeps 1 of the ~51 shield base; the target's 1 VIT DEF takes it.
      defender = build(:mob_combatant, def: 98, vit: 0, element: {:neutral, 1})

      assert {:ok, %{damage: 0}} =
               DamageCalculator.calculate_damage(player, defender,
                 shield_base: 40,
                 skill_ratio: 300,
                 element: :neutral,
                 skip_crit: true
               )
    end

    test "mob ignores the shield base and uses its ordinary base attack" do
      # ATK 0 rolls 0; Renewal adds STR 10 + level 5, classic adds no status ATK.
      mob = build(:mob_combatant, atk: 0, str: 10, base_level: 5)
      expected = mode_value(15, 0)

      assert {:ok, ^expected} = DamageCalculator.calculate_base_attack(mob, shield_base: 999)
    end
  end

  describe "apply_modifier_pipeline/3" do
    test "applies all modifiers in sequence" do
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 110 end)
      stub(RaceModifiers, :player_race, fn -> :human end)
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.5 end)

      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ ->
        %{damage_bonus: 10, damage_multiplier: 0.1}
      end)

      attacker = build(:player_combatant)
      defender = build(:mob_combatant)

      assert {:ok, result} = DamageCalculator.apply_modifier_pipeline(100, attacker, defender)

      # Should apply size (1.1) * race (1.2) * element (1.5) + damage bonus (10) * multiplier (1.1)
      # = 100 * 1.1 * 1.2 * 1.5 = 198, then (198 + 10) * 1.1 = 228.8
      # Should be significantly higher than base
      assert result > 100
    end

    test "skip_status_atk drops the flat status channels; the ATK percent still applies" do
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(RaceModifiers, :player_race, fn -> :human end)
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.0 end)

      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ ->
        %{damage_bonus: 10, atk_bonus: 20, watk: 30, atk_rate: 100, damage_multiplier: 0.5}
      end)

      attacker = build(:mob_combatant)
      defender = build(:mob_combatant)

      assert {:ok, 390} = DamageCalculator.apply_modifier_pipeline(100, attacker, defender)

      # 100 at the 200 percent is 200, then the 1.5 multiplier.
      assert {:ok, 300} =
               DamageCalculator.apply_modifier_pipeline(100, attacker, defender,
                 skip_status_atk: true
               )
    end

    test "handles no modifiers gracefully" do
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(RaceModifiers, :player_race, fn -> :human end)
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.0 end)
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)

      attacker = build(:player_combatant)
      defender = build(:mob_combatant)

      assert {:ok, result} = DamageCalculator.apply_modifier_pipeline(100, attacker, defender)
      # No modifiers = no change
      assert result == 100
    end

    test "adds a percentage of the normal attack as second-element damage (Magnum Break's fire aura)" do
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(RaceModifiers, :player_race, fn -> :human end)

      CombatTestHelper.stub_element_coefficient(fn
        :fire, _, _, _ -> 2.0
        _, _, _, _ -> 1.0
      end)

      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ ->
        %{{:pseudo_element_atk, :fire} => 20}
      end)

      attacker = build(:player_combatant, weapon_element: :neutral)
      defender = build(:mob_combatant, element: {:earth, 1})

      assert {:ok, result} = DamageCalculator.apply_modifier_pipeline(100, attacker, defender)

      # Classic: 100 neutral, plus 20% of the player's own normal attack taken as
      # fire. The unarmed normal attack is status ATK 5 + 0 + 1 + 1 = 7, after
      # DEF 10 and the minimum soft DEF 7 * 90 / 100 - 1 = 5, doubled by the fire
      # table to 10: 100 + 10 * 20 / 100. Renewal adds the share to weapon
      # components, never to a replaced scalar base.
      assert result == mode_value(100, 102)
    end

    test "status weapon ATK (:watk) is not read by the scalar: it lives in the weapon roll" do
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(RaceModifiers, :player_race, fn -> :human end)
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.0 end)
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{watk: 30} end)

      attacker = build(:player_combatant)
      defender = build(:mob_combatant)

      assert {:ok, 100} = DamageCalculator.apply_modifier_pipeline(100, attacker, defender)
    end
  end

  describe "apply_defense_formula/2" do
    test "applies renewal defense formula to player" do
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)

      # Soft defense
      player = build(:player_combatant, vit: 20)
      # Hard defense
      player = %{player | combat_stats: %{player.combat_stats | def: 10}}

      assert {:ok, final_damage} = DamageCalculator.apply_defense_formula(200, player)

      # Should apply Renewal formula: Attack * (4000 + eDEF) / (4000 + eDEF*10) - sDEF
      # Expected: 200 * (4000 + 10) / (4000 + 100) - 20
      # = 200 * 4010 / 4100 - 20 = ~195.85 - 20 = ~176
      assert final_damage > 0
      # Should be less than original attack due to defense
      assert final_damage < 200
    end

    test "equipment def2_rate scales player soft DEF" do
      stub(:rand, :uniform, fn _sides -> 1 end)
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)

      player = build(:player_combatant, vit: 40)
      player = %{player | combat_stats: %{player.combat_stats | def: 0}}
      boosted = %{player | equip_modifiers: %{def2_rate: 50}}

      assert {:ok, base_damage} = DamageCalculator.apply_defense_formula(200, player)
      assert {:ok, boosted_damage} = DamageCalculator.apply_defense_formula(200, boosted)
      assert base_damage - boosted_damage == if(GameMode.mode() == :renewal, do: 13, else: 16)
    end

    test "applies renewal defense formula to mob" do
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)

      mob = build(:mob_combatant, def: 15)

      assert {:ok, final_damage} = DamageCalculator.apply_defense_formula(150, mob)

      # Mobs have no soft defense in our implementation
      # Expected: 150 * (4000 + 15) / (4000 + 150) - 0
      assert final_damage > 0
      assert final_damage < 150
    end

    test "applies renewal defense formula to a skill-unit cell defender" do
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)

      wall = build(:mob_combatant, unit_id: 1, unit_type: :skill_unit, def: 30, soft_def: 5)

      assert {:ok, final_damage} = DamageCalculator.apply_defense_formula(150, wall)

      # Expected: 150 * (4000 + 30) / (4000 + 300) - 5
      assert final_damage > 0
      assert final_damage < 150
    end

    test "ensures minimum damage of 1" do
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)

      # Very high defense vs very low attack
      high_def_player = build(:player_combatant, vit: 100)

      high_def_player = %{
        high_def_player
        | combat_stats: %{high_def_player.combat_stats | def: 500}
      }

      assert {:ok, final_damage} = DamageCalculator.apply_defense_formula(10, high_def_player)
      # Should never be less than 1
      assert final_damage >= 1
    end

    test "handles edge case of hard_def = -400" do
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{def_bonus: -500} end)

      player = build(:player_combatant)
      player = %{player | combat_stats: %{player.combat_stats | def: 100}}

      # Status effect reduces def by 500, making it -400
      assert {:ok, final_damage} = DamageCalculator.apply_defense_formula(100, player)
      # Should handle division by zero case
      assert final_damage > 0
    end

    test "applies status effect defense modifiers" do
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ ->
        %{def_bonus: 50, vit_bonus: 10, defense_multiplier: 0.2}
      end)

      player = build(:player_combatant, vit: 20)
      player = %{player | combat_stats: %{player.combat_stats | def: 10}}

      assert {:ok, final_damage} = DamageCalculator.apply_defense_formula(200, player)

      # Should apply status effect bonuses:
      # hard_def = (10 + 50) * 1.2 = 72
      # soft_def = (20 + 10) * 1.2 = 36
      assert final_damage > 0
    end

    test "SC_DEFSET replaces both hard and soft DEF before equipment ignore" do
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)

      defender = build(:player_combatant, unit_id: 7_001, vit: 80)
      defender = %{defender | combat_stats: %{defender.combat_stats | def: 200}}
      reference = build(:player_combatant, unit_id: 7_002, vit: 1)

      reference = %{
        reference
        | combat_stats: %{reference.combat_stats | def: 1, soft_def: 1}
      }

      :ok = StatusStorage.apply_status(:player, 7_001, :sc_defset, val1: 1)
      on_exit(fn -> StatusStorage.remove_status(:player, 7_001, :sc_defset) end)

      assert DamageCalculator.apply_defense_formula(200, defender) ==
               DamageCalculator.apply_defense_formula(200, reference)
    end
  end

  describe "calculate_damage/3 with skill modifiers" do
    setup do
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.0 end)
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(RaceModifiers, :player_race, fn -> :human end)
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)
      :ok
    end

    test "skill_ratio scales damage above the 100% baseline" do
      attacker = build(:player_combatant)
      defender = build(:mob_combatant)

      assert {:ok, %{damage: baseline}} =
               DamageCalculator.calculate_damage(attacker, defender, skill_ratio: 100)

      assert {:ok, %{damage: bashed}} =
               DamageCalculator.calculate_damage(attacker, defender, skill_ratio: 400)

      assert bashed > baseline
    end

    test "skip_crit returns a non-critical result without reading race critical bonuses" do
      stub(EquipmentBonuses, :critical_add_race_rate, fn _, _ ->
        flunk("race critical bonus must be skipped when skip_crit is set")
      end)

      attacker = build(:player_combatant)
      defender = build(:mob_combatant)

      assert {:ok, %{is_critical: false}} =
               DamageCalculator.calculate_damage(attacker, defender,
                 skill_ratio: 130,
                 skip_crit: true
               )
    end

    test "force_crit stays forced without reading race critical bonuses" do
      stub(EquipmentBonuses, :critical_add_race_rate, fn _, _ ->
        flunk("race critical bonus must be skipped when force_crit is set")
      end)

      attacker = build(:player_combatant)
      defender = build(:mob_combatant)

      assert {:ok, %{is_critical: true}} =
               DamageCalculator.calculate_damage(attacker, defender, force_crit: true)
    end

    test "bonus_atk adds a flat amount of pre-defense damage" do
      # def 0 defender: defense formula is a no-op, so a flat bonus_atk flows
      # straight through to the final damage.
      attacker = build(:player_combatant)
      defender = build(:mob_combatant, def: 0)

      :rand.seed(:exsss, {1, 2, 3})

      assert {:ok, %{damage: baseline}} =
               DamageCalculator.calculate_damage(attacker, defender, skip_crit: true)

      :rand.seed(:exsss, {1, 2, 3})

      assert {:ok, %{damage: boosted}} =
               DamageCalculator.calculate_damage(attacker, defender,
                 bonus_atk: 25,
                 skip_crit: true
               )

      assert boosted == baseline + 25
    end

    test "fixed_damage returns exactly that value regardless of stats" do
      attacker = build(:player_combatant)

      for def_value <- [0, 50, 500] do
        defender = build(:mob_combatant, def: def_value)

        assert {:ok, %{damage: 50, is_critical: false}} =
                 DamageCalculator.calculate_damage(attacker, defender,
                   fixed_damage: 50,
                   skill_ratio: 400,
                   skip_crit: false
                 )
      end
    end
  end

  describe "calculate_damage_simple_defense/3" do
    setup do
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.0 end)
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(RaceModifiers, :player_race, fn -> :human end)
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)

      :ok
    end

    test "drops hard DEF as a flat subtraction, not the renewal curve" do
      attacker = build(:player_combatant, flat_atk: 100)
      undefended = build(:mob_combatant, def: 0)
      defended = build(:mob_combatant, def: 100)

      # Scale damage well above the DEF so neither result hits the min-1 clamp.
      opts = [skill_ratio: 1_000, skip_crit: true]

      :rand.seed(:exsss, {7, 8, 9})

      assert {:ok, %{damage: without_def}} =
               DamageCalculator.calculate_damage_simple_defense(attacker, undefended, opts)

      :rand.seed(:exsss, {7, 8, 9})

      assert {:ok, %{damage: with_def}} =
               DamageCalculator.calculate_damage_simple_defense(attacker, defended, opts)

      # A mob carries no soft DEF, so 100 hard DEF is subtracted flat.
      assert without_def - with_def == 100
    end

    test "still clamps to a minimum of 1 against overwhelming DEF" do
      attacker = build(:player_combatant)
      wall = build(:mob_combatant, def: 100_000)

      assert {:ok, %{damage: 1}} =
               DamageCalculator.calculate_damage_simple_defense(attacker, wall, skip_crit: true)
    end
  end

  describe "calculate_damage_ignoring_defense/3" do
    test "returns an integer even when the modifier pipeline yields a float" do
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 0.75 end)
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(RaceModifiers, :player_race, fn -> :human end)
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)

      attacker = build(:player_combatant, flat_atk: 101)
      defender = build(:mob_combatant, def: 50)

      assert {:ok, %{damage: damage}} =
               DamageCalculator.calculate_damage_ignoring_defense(attacker, defender,
                 base_damage: 101,
                 skip_crit: true
               )

      assert is_integer(damage)
      assert damage > 1
    end
  end

  defp recalculated_target(mob, entries) do
    calculated = MobStats.recalculate(mob, entries, ["Def", "Def2"])
    MobState.to_combatant(%{mob | calculated: calculated})
  end

  describe "mob status modifier lookup key" do
    setup do
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.0 end)
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(RaceModifiers, :player_race, fn -> :human end)

      :ok
    end

    test "sc_provoke on mob lowers effective DEF in damage calculation" do
      mob = build(:mob_state, instance_id: 5003)
      mob = %{mob | base: %{mob.base | def: 50}}
      player = build(:player_combatant, flat_atk: 100)
      provoke = build(:status_entry, type: :sc_provoke, val3: 50)

      {:ok, result_with_provoke} =
        DamageCalculator.calculate_damage(player, recalculated_target(mob, [provoke]),
          base_damage: 500,
          skip_crit: true
        )

      {:ok, result_without_provoke} =
        DamageCalculator.calculate_damage(player, recalculated_target(mob, []),
          base_damage: 500,
          skip_crit: true
        )

      assert result_with_provoke.damage > result_without_provoke.damage
    end
  end

  describe "Demon Bane additive ATK (vs undead/demon)" do
    setup do
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.0 end)
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(RaceModifiers, :player_race, fn -> :player_human end)
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)
      :ok
    end

    test "raises physical damage vs an undead mob by the exact additive bonus" do
      # def 0 mob: the renewal defense formula is a no-op, so the flat Demon Bane
      # ATK flows straight through to the final damage. base_level 40, level 5 =>
      # 5 * (40/20 + 3) = 25.
      attacker = build(:player_combatant, base_level: 40, demon_bane_level: 5)
      undead_mob = build(:mob_combatant, race: :undead, element: :undead, def: 0)

      :rand.seed(:exsss, {1, 2, 3})

      {:ok, %{damage: with_bane}} =
        DamageCalculator.calculate_damage(attacker, undead_mob, skip_crit: true)

      :rand.seed(:exsss, {1, 2, 3})

      {:ok, %{damage: without_bane}} =
        DamageCalculator.calculate_damage(
          %{attacker | demon_bane_level: 0},
          undead_mob,
          skip_crit: true
        )

      assert with_bane - without_bane == 25
    end

    test "leaves physical damage unchanged vs a non-undead/demon target" do
      attacker = build(:player_combatant, base_level: 40, demon_bane_level: 5)
      brute_mob = build(:mob_combatant, race: :brute, def: 0)

      :rand.seed(:exsss, {1, 2, 3})

      {:ok, %{damage: with_bane}} =
        DamageCalculator.calculate_damage(attacker, brute_mob, skip_crit: true)

      :rand.seed(:exsss, {1, 2, 3})

      {:ok, %{damage: without_bane}} =
        DamageCalculator.calculate_damage(
          %{attacker | demon_bane_level: 0},
          brute_mob,
          skip_crit: true
        )

      assert with_bane == without_bane
    end

    test "Demon Bane mastery is reduced by Renewal DEF and added after classic DEF" do
      attacker = build(:player_combatant, base_level: 40, demon_bane_level: 5)
      undead_mob = build(:mob_combatant, race: :undead, element: :undead, def: 60)

      :rand.seed(:exsss, {1, 2, 3})

      {:ok, %{damage: with_bane}} =
        DamageCalculator.calculate_damage(attacker, undead_mob, skip_crit: true)

      :rand.seed(:exsss, {1, 2, 3})

      {:ok, %{damage: without_bane}} =
        DamageCalculator.calculate_damage(
          %{attacker | demon_bane_level: 0},
          undead_mob,
          skip_crit: true
        )

      delta = with_bane - without_bane
      assert delta == mode_value(22, 25)
    end
  end

  describe "Beast Bane additive ATK (vs Brute/Insect)" do
    setup do
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.0 end)
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(RaceModifiers, :player_race, fn -> :player_human end)
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)
      :ok
    end

    test "raises physical damage vs a Brute mob by exactly four ATK per level" do
      attacker = build(:player_combatant, beast_bane_level: 5)
      brute_mob = build(:mob_combatant, race: :brute, def: 0)

      :rand.seed(:exsss, {1, 2, 3})

      {:ok, %{damage: with_bane}} =
        DamageCalculator.calculate_damage(attacker, brute_mob, skip_crit: true)

      :rand.seed(:exsss, {1, 2, 3})

      {:ok, %{damage: without_bane}} =
        DamageCalculator.calculate_damage(
          %{attacker | beast_bane_level: 0},
          brute_mob,
          skip_crit: true
        )

      assert with_bane - without_bane == 20
    end

    test "raises physical damage vs an Insect mob by exactly four ATK per level" do
      attacker = build(:player_combatant, beast_bane_level: 3)
      insect_mob = build(:mob_combatant, race: :insect, def: 0)

      :rand.seed(:exsss, {1, 2, 3})

      {:ok, %{damage: with_bane}} =
        DamageCalculator.calculate_damage(attacker, insect_mob, skip_crit: true)

      :rand.seed(:exsss, {1, 2, 3})

      {:ok, %{damage: without_bane}} =
        DamageCalculator.calculate_damage(
          %{attacker | beast_bane_level: 0},
          insect_mob,
          skip_crit: true
        )

      assert with_bane - without_bane == 12
    end

    test "Beast Bane mastery is reduced by Renewal DEF and added after classic DEF" do
      attacker = build(:player_combatant, beast_bane_level: 5)
      brute_mob = build(:mob_combatant, race: :brute, def: 60)

      :rand.seed(:exsss, {1, 2, 3})

      {:ok, %{damage: with_bane}} =
        DamageCalculator.calculate_damage(attacker, brute_mob, skip_crit: true)

      :rand.seed(:exsss, {1, 2, 3})

      {:ok, %{damage: without_bane}} =
        DamageCalculator.calculate_damage(
          %{attacker | beast_bane_level: 0},
          brute_mob,
          skip_crit: true
        )

      delta = with_bane - without_bane
      assert delta == mode_value(18, 20)
    end
  end

  describe "Divine Protection soft-DEF (vs undead/demon attacker)" do
    setup do
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)
      :ok
    end

    test "reduces physical damage taken from an undead attacker by the exact soft-DEF bonus" do
      # base_level 50, level 5 => (50/25 + 3) * 5 + 0.5 = 25.5 -> 25 soft-DEF,
      # subtracted from the final damage by the renewal defense formula.
      undead_attacker = build(:mob_combatant, race: :undead, element: :undead)
      defender = build(:player_combatant, base_level: 50, vit: 5)
      defender = %{defender | combat_stats: %{defender.combat_stats | def: 10}}
      with_dp = %{defender | divine_protection_level: 5}

      {:ok, dmg_no_dp} = DamageCalculator.apply_defense_formula(200, defender, undead_attacker)
      {:ok, dmg_dp} = DamageCalculator.apply_defense_formula(200, with_dp, undead_attacker)

      assert dmg_no_dp - dmg_dp == 25
    end

    test "leaves damage from a non-undead/demon attacker unchanged" do
      brute_attacker = build(:mob_combatant, race: :brute)
      defender = build(:player_combatant, base_level: 50, vit: 5)
      defender = %{defender | combat_stats: %{defender.combat_stats | def: 10}}
      with_dp = %{defender | divine_protection_level: 5}

      {:ok, dmg_no_dp} = DamageCalculator.apply_defense_formula(200, defender, brute_attacker)
      {:ok, dmg_dp} = DamageCalculator.apply_defense_formula(200, with_dp, brute_attacker)

      assert dmg_no_dp == dmg_dp
    end

    test "apply_defense_formula/2 without an attacker applies no Divine Protection" do
      defender = build(:player_combatant, base_level: 50, vit: 5)
      defender = %{defender | combat_stats: %{defender.combat_stats | def: 10}}
      with_dp = %{defender | divine_protection_level: 5}

      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)

      {:ok, dmg_plain} = DamageCalculator.apply_defense_formula(200, defender)
      {:ok, dmg_with_dp_field} = DamageCalculator.apply_defense_formula(200, with_dp)

      assert dmg_plain == dmg_with_dp_field
    end
  end

  describe "Dragonology physical race modifier (vs Dragon race)" do
    setup do
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.0 end)
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)
      :ok
    end

    test "raises physical damage vs a Dragon-race mob by 4*lv percent, levels 1 and 5" do
      dragon = build(:mob_combatant, race: :dragon)
      attacker_lv0 = build(:player_combatant, dragonology_level: 0)
      attacker_lv1 = build(:player_combatant, dragonology_level: 1)
      attacker_lv5 = build(:player_combatant, dragonology_level: 5)

      {:ok, base} = DamageCalculator.apply_modifier_pipeline(1000, attacker_lv0, dragon)
      {:ok, lv1} = DamageCalculator.apply_modifier_pipeline(1000, attacker_lv1, dragon)
      {:ok, lv5} = DamageCalculator.apply_modifier_pipeline(1000, attacker_lv5, dragon)

      assert lv1 == base * 1.04
      assert lv5 == base * 1.20
    end

    test "leaves physical damage unchanged vs a non-Dragon mob" do
      brute = build(:mob_combatant, race: :brute)
      attacker = build(:player_combatant, dragonology_level: 5)
      no_skill = %{attacker | dragonology_level: 0}

      {:ok, with_skill_dmg} = DamageCalculator.apply_modifier_pipeline(1000, attacker, brute)
      {:ok, without_skill_dmg} = DamageCalculator.apply_modifier_pipeline(1000, no_skill, brute)

      assert with_skill_dmg == without_skill_dmg
    end

    test "reduces physical damage taken from a Dragon-race attacker by 4*lv percent" do
      dragon_attacker = build(:mob_combatant, race: :dragon)
      defender_lv0 = build(:player_combatant, dragonology_level: 0)
      defender_lv5 = build(:player_combatant, dragonology_level: 5)

      {:ok, base} = DamageCalculator.apply_modifier_pipeline(1000, dragon_attacker, defender_lv0)

      {:ok, resisted} =
        DamageCalculator.apply_modifier_pipeline(1000, dragon_attacker, defender_lv5)

      assert resisted == base * 0.80
    end

    test "leaves physical damage unchanged from a non-Dragon attacker" do
      brute_attacker = build(:mob_combatant, race: :brute)
      defender = build(:player_combatant, dragonology_level: 5)
      no_skill = %{defender | dragonology_level: 0}

      {:ok, with_skill_dmg} =
        DamageCalculator.apply_modifier_pipeline(1000, brute_attacker, defender)

      {:ok, without_skill_dmg} =
        DamageCalculator.apply_modifier_pipeline(1000, brute_attacker, no_skill)

      assert with_skill_dmg == without_skill_dmg
    end
  end

  describe "Divine Protection, Demon Bane and Beast Bane do not affect magic" do
    test "magic damage is identical regardless of passive physical damage levels" do
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.0 end)

      attacker =
        build(:player_combatant, combat_stats: %CombatStats{matk: 300, mdef: 0, soft_mdef: 0})

      defender =
        build(:mob_combatant,
          element: {:neutral, 1},
          combat_stats: %CombatStats{matk: 0, mdef: 10, soft_mdef: 5}
        )

      {:ok, plain} = MagicDamageCalculator.calculate_magic_damage(attacker, defender)

      {:ok, boosted} =
        MagicDamageCalculator.calculate_magic_damage(
          %{attacker | demon_bane_level: 10, beast_bane_level: 10},
          %{defender | divine_protection_level: 10}
        )

      assert plain.damage == boosted.damage
    end
  end

  describe "physical damage suppression flags" do
    setup do
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.0 end)
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)
      :ok
    end

    for weapon_type <- @weapon_types, size <- [:small, :medium, :large] do
      test "player #{weapon_type} against #{size} retains the size modifier by default" do
        attacker =
          build(:player_combatant,
            weapon: %{type: unquote(weapon_type), element: :neutral, size: :all}
          )

        defender = build(:mob_combatant, size: unquote(size))
        base_damage = 1_200

        assert {:ok, damage} =
                 DamageCalculator.apply_modifier_pipeline(base_damage, attacker, defender)

        expected =
          base_damage * SizeModifiers.get_modifier(unquote(weapon_type), unquote(size), false) /
            100

        assert damage == expected
      end

      test "a monster with #{weapon_type} against #{size} takes no size modifier" do
        attacker =
          build(:mob_combatant,
            weapon: %{type: unquote(weapon_type), element: :neutral, size: :all}
          )

        defender = build(:mob_combatant, size: unquote(size))

        assert {:ok, 1_200} = DamageCalculator.apply_modifier_pipeline(1_200, attacker, defender)
      end
    end

    test "ignore_size_penalty bypasses a dagger's large-target penalty" do
      attacker = build(:player_combatant, weapon_type: :dagger)
      attacker = put_in(attacker.combat_stats.ignore_size_penalty, true)

      defender = build(:mob_combatant, size: :large)

      assert {:ok, 1_200} =
               DamageCalculator.apply_modifier_pipeline(1_200, attacker, defender)
    end

    test "equipment bNoSizeFix bypasses a dagger's large-target penalty" do
      attacker =
        build(:player_combatant, weapon_type: :dagger, equip_modifiers: %{no_size_fix: 1})

      defender = build(:mob_combatant, size: :large)

      assert {:ok, 1_200} =
               DamageCalculator.apply_modifier_pipeline(1_200, attacker, defender)
    end

    test "max_weapon_damage always uses the true upper endpoint" do
      attacker = put_in(player_with_weapon(100).combat_stats.max_weapon_damage, true)

      :rand.seed(:exsss, {1, 2, 3})

      assert Enum.all?(1..100, fn _ ->
               DamageCalculator.calculate_base_attack(attacker) == {:ok, mode_value(120, 100)}
             end)
    end

    test "normal weapon damage uses inclusive Renewal and exclusive classic upper bounds" do
      attacker = player_with_weapon(100)

      :rand.seed(:exsss, {1, 2, 3})

      assert Enum.all?(1..100, fn _ ->
               {:ok, damage} = DamageCalculator.calculate_base_attack(attacker)
               damage in mode_value(80..120, 0..99)
             end)
    end

    test "max weapon damage retains hand-local overrefine and the mode-specific zero result" do
      maximized =
        player_with_weapon(100)
        |> put_in([Access.key(:combat_stats), Access.key(:max_weapon_damage)], true)
        |> put_in([Access.key(:right_hand), Access.key(:overrefine_band)], 9)

      {:ok, overrefined} = DamageCalculator.calculate_base_attack(maximized)
      assert overrefined in mode_value(121..129, 101..109)

      zero = put_in(player_with_weapon(0).combat_stats.max_weapon_damage, true)
      assert DamageCalculator.calculate_base_attack(zero) == {:ok, 0}

      expected = mode_value(1, 0)

      assert {:ok, %{damage: ^expected}} =
               DamageCalculator.calculate_damage(
                 zero,
                 build(:mob_combatant, def: 0),
                 skip_crit: true
               )
    end
  end

  describe "calculate_base_attack/1 weapon-ATK path" do
    test "flat equipment ATK raises base attack without becoming weapon variance" do
      bare_handed = build(:player_combatant)
      equipped = build(:player_combatant, flat_atk: 100)

      {:ok, bare_handed_atk} = DamageCalculator.calculate_base_attack(bare_handed)
      {:ok, equipped_atk} = DamageCalculator.calculate_base_attack(equipped)

      assert equipped_atk == bare_handed_atk + 100
    end

    test "mob base attack is unaffected by the player weapon-ATK path change" do
      mob = build(:mob_combatant, atk: 100, str: 10, base_level: 5)

      results =
        for _ <- 1..50 do
          {:ok, atk} = DamageCalculator.calculate_base_attack(mob)
          atk
        end

      assert Enum.all?(results, fn atk -> atk >= 95 and atk <= 134 end)
    end

    test "adds a per-hit overrefine extra within 1..band to the weapon-ATK contribution" do
      overrefine_band = 9

      :rand.seed(:exsss, {1, 2, 3})
      bare = player_with_weapon(100)
      {:ok, base_atk} = DamageCalculator.calculate_base_attack(bare)

      :rand.seed(:exsss, {1, 2, 3})
      refined = put_in(bare.right_hand.overrefine_band, overrefine_band)

      {:ok, boosted_atk} = DamageCalculator.calculate_base_attack(refined)

      assert (boosted_atk - base_atk) in 1..overrefine_band
    end

    test "an overrefine_band of 0 adds nothing to the weapon-ATK contribution" do
      :rand.seed(:exsss, {1, 2, 3})
      bare = player_with_weapon(100)
      {:ok, base_atk} = DamageCalculator.calculate_base_attack(bare)

      :rand.seed(:exsss, {1, 2, 3})
      zero_band = put_in(bare.right_hand.overrefine_band, 0)
      {:ok, same_atk} = DamageCalculator.calculate_base_attack(zero_band)

      assert same_atk == base_atk
    end
  end

  describe "calculate_base_attack/1 mastery bonus" do
    test "adds combat_stats.passive_atk for a player attacker" do
      :rand.seed(:exsss, {1, 2, 3})
      no_bonus = build(:player_combatant, passive_atk: 0)
      {:ok, base} = DamageCalculator.calculate_base_attack(no_bonus)

      :rand.seed(:exsss, {1, 2, 3})
      with_bonus = build(:player_combatant, passive_atk: 20)
      {:ok, boosted} = DamageCalculator.calculate_base_attack(with_bonus)

      assert boosted == base + 20
    end

    test "mob attacker is unaffected by passive_atk mastery" do
      mob = build(:mob_combatant, atk: 0, str: 10, base_level: 5)
      mob = put_in(mob.combat_stats.passive_atk, 20)
      # ATK 0 rolls 0; only Renewal adds STR 10 + level 5, never passive mastery.
      expected = mode_value(15, 0)
      assert {:ok, ^expected} = DamageCalculator.calculate_base_attack(mob)
    end
  end

  describe "P.Atk / Res physical integration" do
    setup do
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.0 end)
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(RaceModifiers, :player_race, fn -> :human end)
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)
      :ok
    end

    test "P.Atk doubles Renewal's eligible contribution and is inert in classic" do
      attacker = build(:player_combatant)
      patk_attacker = put_in(attacker.combat_stats.patk, 100)
      defender = build(:mob_combatant, def: 0)

      :rand.seed(:exsss, {1, 2, 3})

      {:ok, %{damage: baseline}} =
        DamageCalculator.calculate_damage(attacker, defender, skip_crit: true)

      :rand.seed(:exsss, {1, 2, 3})

      {:ok, %{damage: doubled}} =
        DamageCalculator.calculate_damage(patk_attacker, defender, skip_crit: true)

      assert {baseline, doubled} == mode_value({20, 40}, {6, 6})
    end

    test "Res reduces Renewal pre-DEF damage by 40% and is inert in classic" do
      attacker = build(:player_combatant)
      defender = build(:mob_combatant, def: 0)
      res_defender = put_in(defender.combat_stats.res, 400)

      :rand.seed(:exsss, {1, 2, 3})

      {:ok, %{damage: baseline}} =
        DamageCalculator.calculate_damage(attacker, defender, skip_crit: true)

      :rand.seed(:exsss, {1, 2, 3})

      {:ok, %{damage: reduced}} =
        DamageCalculator.calculate_damage(attacker, res_defender, skip_crit: true)

      assert {baseline, reduced} == mode_value({20, 12}, {6, 6})
    end

    test "fixed_damage bypasses both P.Atk and Res" do
      attacker = build(:player_combatant)
      patk_attacker = put_in(attacker.combat_stats.patk, 100)
      defender = build(:mob_combatant)
      res_defender = put_in(defender.combat_stats.res, 400)

      assert {:ok, %{damage: 50}} =
               DamageCalculator.calculate_damage(patk_attacker, res_defender,
                 fixed_damage: 50,
                 skip_crit: true
               )
    end
  end

  describe "status combat modifiers (atk_rate / def_rate / phys_damage_reduction)" do
    setup do
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.0 end)
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(RaceModifiers, :player_race, fn -> :human end)
      :ok
    end

    test "atk_rate scales physical damage additively" do
      # def 0 defender: the renewal formula is a no-op, so a +100% atk_rate on the
      # attacker exactly doubles the final damage.
      attacker = build(:player_combatant)
      defender = build(:mob_combatant, unit_id: 2001, def: 0)

      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)
      :rand.seed(:exsss, {1, 2, 3})
      {:ok, base} = DamageCalculator.calculate_damage(attacker, defender, skip_crit: true)

      stub(ModifierCalculator, :get_battle_modifiers, fn
        :player, 1001 -> %{atk_rate: 100}
        _, _ -> %{}
      end)

      :rand.seed(:exsss, {1, 2, 3})
      {:ok, boosted} = DamageCalculator.calculate_damage(attacker, defender, skip_crit: true)

      assert {base.damage, boosted.damage} == mode_value({20, 40}, {6, 13})
    end

    test "a status script ATK rate acts as the equipment bAtkRate in renewal and not at all in classic" do
      attacker =
        put_in(
          player_with_weapon(100),
          [Access.key(:combat_stats), Access.key(:max_weapon_damage)],
          true
        )

      equipped = %{attacker | equip_modifiers: Map.put(attacker.equip_modifiers, :atk_rate, 50)}
      defender = build(:mob_combatant, unit_id: 2001, def: 0, soft_def: 0)
      opts = [skip_crit: true]

      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)
      {:ok, base} = DamageCalculator.calculate_damage(attacker, defender, opts)
      {:ok, by_equipment} = DamageCalculator.calculate_damage(equipped, defender, opts)

      stub(ModifierCalculator, :get_battle_modifiers, fn
        :player, 1001 -> %{bonus_atk_rate: 50}
        _, _ -> %{}
      end)

      {:ok, by_status} = DamageCalculator.calculate_damage(attacker, defender, opts)

      assert by_status.damage == by_equipment.damage
      # Renewal: the weapon's maximum roll 120 gains its 50%; classic takes none.
      assert {base.damage, by_status.damage} == mode_value({120, 180}, {99, 99})
    end

    test "a player's non-mastery-stacking skill takes no ATK percent; a monster's always does" do
      player = build(:player_combatant)
      mob = build(:mob_combatant, unit_id: 2002)
      defender = build(:mob_combatant, unit_id: 2001, def: 0, soft_def: 0)

      stub(ModifierCalculator, :get_battle_modifiers, fn
        :player, 1001 -> %{atk_rate: 100}
        :mob, 2002 -> %{atk_rate: 100}
        _, _ -> %{}
      end)

      # Bash stacks masteries, Asura Strike does not. Classic's minimum soft DEF
      # takes 1 from each.
      bash = [base_damage: 100, skip_crit: true, skill_id: 5]
      asura = Keyword.put(bash, :skill_id, 271)
      {doubled, plain} = mode_value({200, 100}, {199, 99})

      assert {:ok, %{damage: ^doubled}} =
               DamageCalculator.calculate_damage(player, defender, bash)

      assert {:ok, %{damage: ^plain}} = DamageCalculator.calculate_damage(player, defender, asura)
      assert {:ok, %{damage: ^doubled}} = DamageCalculator.calculate_damage(mob, defender, bash)
      assert {:ok, %{damage: ^doubled}} = DamageCalculator.calculate_damage(mob, defender, asura)
    end

    @tag game_mode: :pre_renewal
    test "classic applies the ATK percent after the equipment skill rates" do
      attacker = build(:mob_combatant, unit_id: 2002)

      defender =
        build(:mob_combatant,
          unit_id: 2001,
          def: 0,
          soft_def: 0,
          equip_modifiers: %{{:sub_skill, 123} => 50}
        )

      stub(ModifierCalculator, :get_battle_modifiers, fn
        :mob, 2002 -> %{atk_rate: 50}
        _, _ -> %{}
      end)

      # 7 loses the target's 50% skill rate first (4), then takes 150% (6), then
      # the minimum soft DEF 1. The reverse order would truncate to 4.
      assert {:ok, %{damage: 5}} =
               DamageCalculator.calculate_damage(attacker, defender,
                 base_damage: 7,
                 skip_crit: true,
                 skill_id: 123
               )
    end

    test "the ATK percent is capped at 0" do
      attacker = build(:mob_combatant, unit_id: 2002)
      defender = build(:mob_combatant, unit_id: 2001, def: 0, soft_def: 0)

      stub(ModifierCalculator, :get_battle_modifiers, fn
        :mob, 2002 -> %{atk_rate: -150}
        _, _ -> %{}
      end)

      assert {:ok, %{damage: 0}} =
               DamageCalculator.calculate_damage(attacker, defender,
                 base_damage: 100,
                 skip_crit: true
               )
    end

    test "Over Thrust's ratio adds to the skill ratio, and renewal adds the ATK percent to it too" do
      attacker = build(:mob_combatant, unit_id: 2002)
      defender = build(:mob_combatant, unit_id: 2001, def: 0, soft_def: 0)

      stub(ModifierCalculator, :get_battle_modifiers, fn
        :mob, 2002 -> %{skill_ratio: 50, atk_rate: 25}
        _, _ -> %{}
      end)

      # Renewal: 100 at (200 + 50 + 25)% = 275. Classic: 100 at 250% = 250, then
      # at 125% = 312, and the minimum soft DEF takes 1.
      assert {:ok, %{damage: damage}} =
               DamageCalculator.calculate_damage(attacker, defender,
                 base_damage: 100,
                 skill_ratio: 200,
                 skip_crit: true
               )

      assert damage == mode_value(275, 311)
    end

    test "Freeze halves the defender's hard DEF and raises damage" do
      attacker = build(:player_combatant)
      mob = build(:mob_state, instance_id: 2001)
      mob = %{mob | base: %{mob.base | def: 100}}
      freeze = build(:status_entry, type: :sc_freeze)
      opts = [base_damage: 500, skip_crit: true]

      {:ok, base} =
        DamageCalculator.calculate_damage(attacker, recalculated_target(mob, []), opts)

      {:ok, reduced_def} =
        DamageCalculator.calculate_damage(attacker, recalculated_target(mob, [freeze]), opts)

      assert reduced_def.damage > base.damage
    end

    test "phys_damage_reduction shrugs off a percent of final damage and clamps at 100" do
      attacker = build(:player_combatant)
      defender = build(:player_combatant, unit_id: 1002, vit: 1)

      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)
      :rand.seed(:exsss, {1, 2, 3})
      {:ok, base} = DamageCalculator.calculate_damage(attacker, defender, skip_crit: true)

      stub(ModifierCalculator, :get_battle_modifiers, fn
        :player, 1002 -> %{phys_damage_reduction: 50}
        _, _ -> %{}
      end)

      :rand.seed(:exsss, {1, 2, 3})
      {:ok, halved} = DamageCalculator.calculate_damage(attacker, defender, skip_crit: true)

      assert halved.damage < base.damage

      # A reduction over 100 removes the whole card-fixed amount. Renewal player
      # hits apply it per component before defense, whose minimum leaves 1;
      # classic applies it to the finished hit, with no minimum.
      stub(ModifierCalculator, :get_battle_modifiers, fn
        :player, 1002 -> %{phys_damage_reduction: 150}
        _, _ -> %{}
      end)

      :rand.seed(:exsss, {1, 2, 3})

      {:ok, fully_reduced} =
        DamageCalculator.calculate_damage(attacker, defender, skip_crit: true)

      assert fully_reduced.damage == if(GameMode.mode() == :renewal, do: 1, else: 0)
    end
  end

  describe "equipment damage families (physical)" do
    setup do
      # Neutralize the size/element resistance steps so each test isolates the
      # equipment family under test. RaceModifiers is left un-stubbed so the
      # Dragonology passive still runs (0 at level 0).
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.0 end)
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)
      :ok
    end

    test "a +20% vs-brute weapon multiplies damage by exactly 1.2, inert vs a non-brute" do
      attacker = build(:player_combatant, equip_modifiers: %{{:addrace, :brute} => 20})

      plain = build(:player_combatant)
      brute = build(:mob_combatant, race: :brute)
      fish = build(:mob_combatant, race: :fish)

      {:ok, base_vs_brute} = DamageCalculator.apply_modifier_pipeline(1000, plain, brute)
      {:ok, boosted_vs_brute} = DamageCalculator.apply_modifier_pipeline(1000, attacker, brute)

      {:ok, base_vs_fish} = DamageCalculator.apply_modifier_pipeline(1000, plain, fish)
      {:ok, boosted_vs_fish} = DamageCalculator.apply_modifier_pipeline(1000, attacker, fish)

      assert boosted_vs_brute == base_vs_brute * 1.2
      assert boosted_vs_fish == base_vs_fish
    end

    test "bLongAtkRate boosts a bow attacker and is inert on the same sword attacker" do
      target = build(:mob_combatant)

      bow = build(:player_combatant, weapon_type: :bow)
      sword = build(:player_combatant, weapon_type: :sword)

      {:ok, base_bow} = DamageCalculator.apply_modifier_pipeline(1000, bow, target)
      {:ok, base_sword} = DamageCalculator.apply_modifier_pipeline(1000, sword, target)

      {:ok, boosted_bow} =
        DamageCalculator.apply_modifier_pipeline(
          1000,
          %{bow | equip_modifiers: %{long_atk_rate: 20}},
          target
        )

      {:ok, boosted_sword} =
        DamageCalculator.apply_modifier_pipeline(
          1000,
          %{sword | equip_modifiers: %{long_atk_rate: 20}},
          target
        )

      assert boosted_bow == base_bow * 1.2
      assert boosted_sword == base_sword
    end

    test "bShortAtkRate boosts a sword attacker and is inert on the same bow attacker" do
      target = build(:mob_combatant)

      bow = build(:player_combatant, weapon_type: :bow)
      sword = build(:player_combatant, weapon_type: :sword)

      {:ok, base_bow} = DamageCalculator.apply_modifier_pipeline(1000, bow, target)
      {:ok, base_sword} = DamageCalculator.apply_modifier_pipeline(1000, sword, target)

      {:ok, boosted_bow} =
        DamageCalculator.apply_modifier_pipeline(
          1000,
          %{bow | equip_modifiers: %{short_atk_rate: 20}},
          target
        )

      {:ok, boosted_sword} =
        DamageCalculator.apply_modifier_pipeline(
          1000,
          %{sword | equip_modifiers: %{short_atk_rate: 20}},
          target
        )

      assert boosted_sword == base_sword * 1.2
      assert boosted_bow == base_bow
    end

    test "a +20% race family and a +20% size family stack multiplicatively to exactly 1.44" do
      attacker =
        build(:player_combatant,
          equip_modifiers: %{{:addrace, :brute} => 20, {:addsize, :medium} => 20}
        )

      target = build(:mob_combatant, race: :brute, size: :medium)

      {:ok, base} =
        DamageCalculator.apply_modifier_pipeline(
          1000,
          build(:player_combatant),
          target
        )

      {:ok, stacked} = DamageCalculator.apply_modifier_pipeline(1000, attacker, target)

      assert stacked == base * 1.44
    end

    test "a defender {:subrace, attacker-race} card reduces incoming damage by the percent" do
      attacker = build(:player_combatant, race: :player_human)

      plain_defender = build(:player_combatant, unit_id: 1002)
      defender = %{plain_defender | equip_modifiers: %{{:subrace, :player_human} => 20}}

      {:ok, base} = DamageCalculator.apply_modifier_pipeline(1000, attacker, plain_defender)
      {:ok, reduced} = DamageCalculator.apply_modifier_pipeline(1000, attacker, defender)

      assert reduced == base * 0.8
    end

    test "add_def_monster reduces physical damage only from the matching monster id" do
      matching_mob = build(:mob_combatant, monster_id: 1002)
      other_mob = build(:mob_combatant, monster_id: 1099)
      plain = build(:player_combatant)

      equipped = %{
        plain
        | equip_modifiers: %{{:add_def_monster, 1002} => 25}
      }

      {:ok, baseline} = DamageCalculator.apply_modifier_pipeline(1000, matching_mob, plain)
      {:ok, reduced} = DamageCalculator.apply_modifier_pipeline(1000, matching_mob, equipped)
      {:ok, unmatched} = DamageCalculator.apply_modifier_pipeline(1000, other_mob, equipped)

      assert reduced == baseline * 0.75
      assert unmatched == baseline
    end

    test "{:skill_atk, id} applies only when the :skill_id opt matches" do
      skill_id = 1234

      attacker = build(:player_combatant, equip_modifiers: %{{:skill_atk, skill_id} => 50})

      defender = build(:mob_combatant)

      {:ok, without_skill} = DamageCalculator.apply_modifier_pipeline(1000, attacker, defender)

      {:ok, matched} =
        DamageCalculator.apply_modifier_pipeline(1000, attacker, defender, skill_id: skill_id)

      {:ok, mismatched} =
        DamageCalculator.apply_modifier_pipeline(1000, attacker, defender, skill_id: 9999)

      assert without_skill == 1000.0
      assert matched == 1500
      assert mismatched == without_skill
    end

    test "{:skill_atk, id} reaches the full calculate_damage path through the :skill_id opt" do
      skill_id = 1234

      attacker = build(:player_combatant, equip_modifiers: %{{:skill_atk, skill_id} => 100})

      defender = build(:mob_combatant, def: 0)

      :rand.seed(:exsss, {1, 2, 3})

      {:ok, %{damage: without_skill}} =
        DamageCalculator.calculate_damage(attacker, defender, skip_crit: true)

      :rand.seed(:exsss, {1, 2, 3})

      {:ok, %{damage: with_skill}} =
        DamageCalculator.calculate_damage(attacker, defender, skip_crit: true, skill_id: skill_id)

      assert {without_skill, with_skill} == mode_value({20, 40}, {6, 13})
    end

    test "{:addele, e} keys on the defender's own defense element" do
      attacker = build(:player_combatant, equip_modifiers: %{{:addele, :earth} => 20})

      earth_mob = build(:mob_combatant, element: {:earth, 1})
      fire_mob = build(:mob_combatant, element: {:fire, 1})

      {:ok, vs_earth} = DamageCalculator.apply_modifier_pipeline(1000, attacker, earth_mob)
      {:ok, vs_fire} = DamageCalculator.apply_modifier_pipeline(1000, attacker, fire_mob)

      assert vs_earth == 1200
      assert vs_fire == 1000.0
    end

    test "an attacker status {:addele, e} joins the element family with equipment" do
      stub(ModifierCalculator, :get_battle_modifiers, fn
        :player, 1001 -> %{{:addele, :undead} => 25}
        _, _ -> %{}
      end)

      attacker = build(:player_combatant, equip_modifiers: %{{:addele, :undead} => 10})

      undead_mob = build(:mob_combatant, element: {:undead, 1})
      fire_mob = build(:mob_combatant, element: {:fire, 1})

      {:ok, vs_undead} = DamageCalculator.apply_modifier_pipeline(1000, attacker, undead_mob)
      {:ok, vs_fire} = DamageCalculator.apply_modifier_pipeline(1000, attacker, fire_mob)

      assert vs_undead == 1350
      assert vs_fire == 1000.0
    end

    test "{:subele, e} keys on the post-endow effective attack element, not the raw weapon" do
      # The attacker wields a neutral weapon but an :attack_element status endows
      # fire; the defender's {:subele, :fire} card must bite off the endowed
      # element, proving the effective attack element threads to the reduction.
      stub(ModifierCalculator, :get_battle_modifiers, fn
        :player, 1001 -> %{attack_element: :fire}
        _, _ -> %{}
      end)

      attacker = build(:player_combatant, weapon_element: :neutral)

      fire_resist =
        build(:player_combatant, unit_id: 1002, equip_modifiers: %{{:subele, :fire} => 20})

      neutral_resist =
        build(:player_combatant, unit_id: 1002, equip_modifiers: %{{:subele, :neutral} => 20})

      {:ok, reduced} = DamageCalculator.apply_modifier_pipeline(1000, attacker, fire_resist)
      {:ok, inert} = DamageCalculator.apply_modifier_pipeline(1000, attacker, neutral_resist)

      assert reduced == 800
      assert inert == 1000.0
    end

    test "a boss-class defender picks up the {:addclass, :boss} family" do
      attacker = build(:player_combatant, equip_modifiers: %{{:addclass, :boss} => 30})

      boss = build(:mob_combatant, @boss_mob)
      normal = build(:mob_combatant)

      {:ok, vs_boss} = DamageCalculator.apply_modifier_pipeline(1000, attacker, boss)
      {:ok, vs_normal} = DamageCalculator.apply_modifier_pipeline(1000, attacker, normal)

      assert vs_boss == 1300
      assert vs_normal == 1000.0
    end

    test "Dragonology passive and {:addrace, :dragon} equipment sum into one race step" do
      attacker = %{
        build(:player_combatant)
        | dragonology_level: 5,
          equip_modifiers: %{{:addrace, :dragon} => 20}
      }

      dragon = build(:mob_combatant, race: :dragon)

      {:ok, total} = DamageCalculator.apply_modifier_pipeline(1000, attacker, dragon)

      # One race+class accumulator: Dragonology 4*5 + equipment 20 = 40,
      # div(1000 * 140, 100) = 1400 — summed, never compounded.
      assert total == 1400
    end
  end

  describe "ignore-def equipment family (physical defense formula)" do
    setup do
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)
      :ok
    end

    test "100% ignore-def drops the defender's hard DEF contribution to nothing" do
      brute_defender = build(:mob_combatant, race: :brute, def: 100)

      attacker = build(:player_combatant, equip_modifiers: %{{:ignore_def_race, :brute} => 100})

      {:ok, fully_ignored} =
        DamageCalculator.apply_defense_formula(200, brute_defender, attacker)

      assert fully_ignored == 200
    end

    test "0% ignore-def is bit-identical to the no-equipment baseline" do
      brute_defender = build(:mob_combatant, race: :brute, def: 100)

      zero_attacker =
        build(:player_combatant, equip_modifiers: %{{:ignore_def_race, :brute} => 0})

      {:ok, baseline} = DamageCalculator.apply_defense_formula(200, brute_defender)

      {:ok, with_zero_ignore} =
        DamageCalculator.apply_defense_formula(200, brute_defender, zero_attacker)

      assert with_zero_ignore == baseline
    end
  end

  describe "hand-specific cardfix channels" do
    setup do
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.0 end)
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)

      {:ok, left_hand: build(:weapon_hand, item_id: 2, base_atk: 0, slot: :left_hand)}
    end

    test "primary and IgnoreAtkCard preserve scripted aggregate weapon element" do
      attacker =
        build(:player_combatant,
          weapon_type: :dagger,
          weapon_element: :holy,
          right_hand: build(:weapon_hand, element: :fire)
        )

      defender = build(:mob_combatant, def: 0, element: {:earth, 1})

      opts = [base_damage: 1_000, skip_crit: true]

      # Classic takes the hit's attribute step after defense; a renewal player hit
      # with a replaced base takes none outside the Sacrifice group.
      if GameMode.mode() == :pre_renewal do
        expect(ElementModifiers, :adjust_damage, 2, fn damage, adjustment ->
          assert adjustment.attack_element == :holy
          damage
        end)
      else
        reject(&ElementModifiers.adjust_damage/2)
      end

      assert {:ok, _} = DamageCalculator.calculate_damage(attacker, defender, opts)

      assert {:ok, _} =
               DamageCalculator.calculate_damage_ignoring_attacker_cards(attacker, defender, opts)
    end

    test "secondary damage fails when the attacker has no left-hand snapshot" do
      attacker = build(:player_combatant)
      defender = build(:mob_combatant)

      assert {:error, :no_left_hand} =
               DamageCalculator.calculate_secondary_hand_damage(attacker, defender,
                 fixed_damage: 1_000
               )
    end

    test "primary, secondary, and IgnoreAtkCard separate cardfix from equipment DEF-ignore", %{
      left_hand: left_hand
    } do
      attacker =
        build(:player_combatant,
          left_hand: left_hand,
          equip_modifiers: %{
            {:addrace, :brute} => 100,
            {:ignore_def_race, :brute} => 100
          }
        )

      defender = build(:mob_combatant, race: :brute, def: 100)
      opts = [base_damage: 1_000, skip_crit: true]
      primary = 2_000
      without_cards = 1_000
      secondary = mode_value(820, 1)

      assert {:ok, %{damage: ^primary}} =
               DamageCalculator.calculate_damage(attacker, defender, opts)

      assert {:ok, %{damage: ^without_cards}} =
               DamageCalculator.calculate_damage_ignoring_attacker_cards(attacker, defender, opts)

      assert {:ok, %{damage: ^secondary}} =
               DamageCalculator.calculate_secondary_hand_damage(attacker, defender, opts)
    end

    test "component snapshots retain cardfix and DEF-ignore separation without scalar overrides" do
      attacker = player_with_weapon(100)
      left = %{attacker.right_hand | slot: :left_hand, item_id: 2}

      attacker = %{
        attacker
        | left_hand: left,
          equip_modifiers: %{{:addrace, :brute} => 100, {:ignore_def_race, :brute} => 100},
          combat_stats: %{
            attacker.combat_stats
            | atk: 9_999,
              max_weapon_damage: true,
              physical_attack: %{
                status_atk: 20,
                flat_atk: 15,
                mastery_atk: 7,
                weapon_mastery_atk: 7,
                left_weapon_mastery_atk: 7,
                str: 0,
                dex: 0
              }
          }
      }

      defender = build(:mob_combatant, race: :brute, def: 50, soft_def: 10)
      primary = mode_value(317, 284)
      without_cards = mode_value(182, 142)
      secondary = mode_value(135, 64)

      assert {:ok, %{damage: ^primary}} =
               DamageCalculator.calculate_damage(attacker, defender, skip_crit: true)

      assert {:ok, %{damage: ^without_cards}} =
               DamageCalculator.calculate_damage_ignoring_attacker_cards(attacker, defender,
                 skip_crit: true
               )

      assert {:ok, %{damage: ^secondary}} =
               DamageCalculator.calculate_secondary_hand_damage(attacker, defender,
                 skip_crit: true
               )
    end

    test "a skill whose definition ignores attacker cards drops them on the ordinary path" do
      plain = build(:player_combatant, weapon_type: :sword)
      carded = %{plain | equip_modifiers: %{{:addrace, :brute} => 50}}
      defender = build(:mob_combatant, race: :brute, def: 0)
      opts = [base_damage: 1_000, skip_crit: true]

      # Venom Knife (IgnoreAtkCard) against Double Strafe, which takes the card.
      assert DamageCalculator.calculate_damage(carded, defender, [skill_id: 1004] ++ opts) ==
               DamageCalculator.calculate_damage(plain, defender, [skill_id: 1004] ++ opts)

      {:ok, %{damage: boosted}} =
        DamageCalculator.calculate_damage(carded, defender, [skill_id: 46] ++ opts)

      {:ok, %{damage: base}} =
        DamageCalculator.calculate_damage(plain, defender, [skill_id: 46] ++ opts)

      assert boosted > base
    end

    test "only an arrow attack reads the ammunition's cards" do
      defender = build(:mob_combatant, race: :brute)
      arrow_card = %{{:arrow_addrace, :brute} => 50}
      bow = build(:player_combatant, weapon_type: :bow)
      sword = build(:player_combatant, weapon_type: :sword)

      assert {:ok, 1_500} =
               DamageCalculator.apply_modifier_pipeline(
                 1_000,
                 %{bow | equip_modifiers: arrow_card},
                 defender
               )

      assert {:ok, 1_000} =
               DamageCalculator.apply_modifier_pipeline(
                 1_000,
                 %{sword | equip_modifiers: arrow_card},
                 defender
               )

      assert {:ok, 1_500} =
               DamageCalculator.apply_modifier_pipeline(
                 1_000,
                 %{sword | equip_modifiers: arrow_card},
                 defender,
                 skill_id: 46
               )
    end

    test "IgnoreAtkCard and the left hand drop every attacker card, Dragonology included", %{
      left_hand: left_hand
    } do
      attacker =
        build(:player_combatant,
          weapon_type: :sword,
          left_hand: left_hand,
          dragonology_level: 5,
          equip_modifiers: %{
            {:addrace, :dragon} => 100,
            {:skill_atk, 123} => 20,
            short_atk_rate: 25
          }
        )

      defender = build(:mob_combatant, race: :dragon, def: 0)

      stub(ModifierCalculator, :get_battle_modifiers, fn
        :player, 1001 -> %{atk_rate: 50}
        _, _ -> %{}
      end)

      opts = [base_damage: 1_000, skip_crit: true, skill_id: 123]

      no_cards = %{
        attacker
        | equip_modifiers: Map.delete(attacker.equip_modifiers, {:addrace, :dragon})
      }

      # 1000 at ATK +50% is 1500. Dragonology's race card (+20%) and classic's
      # short-attack rate (+25%) are one product (1.2 * 1.25); renewal adds its
      # range rate and then the skill rate (+20%) after DEF, classic the skill rate
      # before its minimum soft DEF of 1.
      primary = mode_value(2_700, 2_698)
      restricted = mode_value(2_250, 1_799)

      assert {:ok, %{damage: ^primary}} =
               DamageCalculator.calculate_damage(no_cards, defender, opts)

      assert {:ok, %{damage: ^restricted}} =
               DamageCalculator.calculate_damage_ignoring_attacker_cards(attacker, defender, opts)

      assert {:ok, %{damage: ^restricted}} =
               DamageCalculator.calculate_secondary_hand_damage(attacker, defender, opts)
    end

    test "primary and IgnoreAtkCard use the left hand magnitude in a left-only loadout" do
      left =
        build(:weapon_hand,
          item_id: 2,
          element: :water,
          base_atk: 50,
          refine_atk: 10,
          slot: :left_hand
        )

      attacker =
        build(:player_combatant,
          str: 0,
          dex: 0,
          luk: 0,
          base_level: 0,
          left_hand: left,
          weapon: %{type: :dagger, element: :water, size: :all}
        )

      attacker = %{
        attacker
        | combat_stats: %{attacker.combat_stats | atk: 60, max_weapon_damage: true}
      }

      defender = build(:mob_combatant, def: 0)

      expected = mode_value(62, 59)

      assert {:ok, %{damage: ^expected}} =
               DamageCalculator.calculate_damage(attacker, defender, skip_crit: true)

      assert {:ok, %{damage: ^expected}} =
               DamageCalculator.calculate_damage_ignoring_attacker_cards(attacker, defender,
                 skip_crit: true
               )
    end

    test "each calculator reconstructs weapon ATK, refine, overrefine, and element from its selected hand" do
      right = build(:weapon_hand, element: :fire, refine_atk: 20)

      left =
        build(:weapon_hand,
          item_id: 2,
          element: :water,
          base_atk: 50,
          refine_atk: 10,
          overrefine_band: 1,
          slot: :left_hand
        )

      attacker =
        build(:player_combatant,
          str: 0,
          dex: 0,
          luk: 0,
          base_level: 0,
          flat_atk: 30,
          right_hand: right,
          left_hand: left,
          weapon: %{type: :dagger, element: :fire, size: :all}
        )

      attacker = %{
        attacker
        | combat_stats: %{
            attacker.combat_stats
            | atk: 210,
              max_weapon_damage: true,
              overrefine_band: 1
          }
      }

      defender = build(:mob_combatant, def: 0, element: {:earth, 1})

      CombatTestHelper.stub_element_coefficient(fn
        :neutral, _, _, _ -> 1.0
        :fire, _, _, _ -> 1.0
        :water, _, _, _ -> 2.0
      end)

      primary = mode_value(155, 149)
      secondary = mode_value(186, 180)

      assert {:ok, %{damage: ^primary}} =
               DamageCalculator.calculate_damage(attacker, defender, skip_crit: true)

      assert {:ok, %{damage: ^primary}} =
               DamageCalculator.calculate_damage_ignoring_attacker_cards(attacker, defender,
                 skip_crit: true
               )

      assert {:ok, %{damage: ^secondary}} =
               DamageCalculator.calculate_secondary_hand_damage(attacker, defender,
                 skip_crit: true
               )
    end
  end

  describe "status combat-families bridge (damage-taken side)" do
    setup do
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.0 end)
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(RaceModifiers, :player_race, fn -> :human end)

      :ok
    end

    defp damage_with_defender_modifiers(attacker, defender, modifiers) do
      defender_id = defender.unit_id

      stub(ModifierCalculator, :get_battle_modifiers, fn
        _, ^defender_id -> modifiers
        _, _ -> %{}
      end)

      :rand.seed(:exsss, {11, 22, 33})
      {:ok, result} = DamageCalculator.calculate_damage(attacker, defender, base_damage: 1_000)
      result.damage
    end

    test "long_atk_def combines equipment and status reductions on ranged damage" do
      attacker = build(:player_combatant, weapon_type: :bow)
      defender = build(:player_combatant, unit_id: 1002, vit: 1)
      equipped = %{defender | equip_modifiers: %{long_atk_def: 20}}

      baseline = damage_with_defender_modifiers(attacker, defender, %{})
      reduced = damage_with_defender_modifiers(attacker, equipped, %{long_atk_def: 10})

      assert_in_delta reduced / baseline, 0.70, 0.02
    end

    test "long_atk_def: 30 reduces long-range weapon damage by 30%" do
      attacker = build(:player_combatant, weapon_type: :bow)
      defender = build(:player_combatant, unit_id: 1002, vit: 1)
      equipped = %{defender | equip_modifiers: %{long_atk_def: 30}}

      baseline = damage_with_defender_modifiers(attacker, defender, %{})
      reduced = damage_with_defender_modifiers(attacker, equipped, %{})

      assert_in_delta reduced / baseline, 0.70, 0.02
    end

    test "long_atk_def leaves melee weapon damage untouched" do
      attacker = build(:player_combatant, weapon_type: :sword)
      defender = build(:mob_combatant, def: 0)
      equipped = %{defender | equip_modifiers: %{long_atk_def: 30}}

      baseline = damage_with_defender_modifiers(attacker, defender, %{})
      melee = damage_with_defender_modifiers(attacker, equipped, %{})

      assert melee == baseline
    end

    test "long_atk_def can remove all ranged damage" do
      attacker = build(:player_combatant, weapon_type: :bow)

      defender =
        build(:player_combatant, unit_id: 1002, vit: 1, equip_modifiers: %{long_atk_def: 100})

      assert damage_with_defender_modifiers(attacker, defender, %{}) == 0
    end

    test "the per-hit ranged opt triggers the reduction with a melee weapon equipped" do
      attacker = build(:player_combatant, weapon_type: :sword)
      defender = build(:player_combatant, unit_id: 1002, vit: 1)

      baseline = damage_with_defender_modifiers(attacker, defender, %{})

      stub(ModifierCalculator, :get_battle_modifiers, fn
        _, unit_id when unit_id == defender.unit_id -> %{long_atk_def: 20}
        _, _ -> %{}
      end)

      :rand.seed(:exsss, {11, 22, 33})

      {:ok, result} =
        DamageCalculator.calculate_damage(attacker, defender, ranged: true, base_damage: 1_000)

      assert_in_delta result.damage / baseline, 0.80, 0.02
    end

    test "a long attack range attacker (ranged mob) triggers the reduction" do
      attacker = build(:mob_combatant, attack_range: 7)
      defender = build(:player_combatant)

      baseline = damage_with_defender_modifiers(attacker, defender, %{})

      reduced = damage_with_defender_modifiers(attacker, defender, %{long_atk_def: 20})

      assert_in_delta reduced / baseline, 0.80, 0.02
    end

    test "a mob defender's elemental status keys reduce no physical damage" do
      defender = build(:mob_combatant, def: 0)

      for {element, key} <- @element_status_keys do
        attacker = build(:player_combatant, weapon_element: element)
        modifiers = %{key => 25}
        baseline = damage_with_defender_modifiers(attacker, defender, %{})
        reduced = damage_with_defender_modifiers(attacker, defender, modifiers)

        assert reduced == baseline
      end
    end

    test "each elemental status key reduces matching physical damage for a player defender" do
      defender = build(:player_combatant, unit_id: 1002, vit: 1)

      for {element, key} <- @element_status_keys do
        mob = build(:mob_combatant)
        attacker = %{mob | weapon: %{mob.weapon | element: element}}
        modifiers = %{key => 25}
        baseline = damage_with_defender_modifiers(attacker, defender, %{})
        reduced = damage_with_defender_modifiers(attacker, defender, modifiers)

        assert_in_delta reduced / baseline, 0.75, 0.02
      end
    end

    test "subele_holy: 25 reduces incoming holy damage ~25%" do
      attacker = build(:player_combatant, weapon_element: :holy)
      defender = build(:player_combatant, unit_id: 1002, vit: 1)

      baseline = damage_with_defender_modifiers(attacker, defender, %{})
      reduced = damage_with_defender_modifiers(attacker, defender, %{subele_holy: 25})

      assert_in_delta reduced / baseline, 0.75, 0.02
    end

    test "an elemental status key is inert against another physical element" do
      attacker = build(:player_combatant, weapon_element: :fire)
      defender = build(:mob_combatant, def: 0)

      baseline = damage_with_defender_modifiers(attacker, defender, %{})
      unaffected = damage_with_defender_modifiers(attacker, defender, %{subele_water: 25})

      assert unaffected == baseline
    end

    test "subrace_demon: 25 reduces damage from a demon-race attacker ~25%" do
      attacker = build(:mob_combatant, race: :demon)
      defender = build(:player_combatant, unit_id: 1002, vit: 1)

      baseline = damage_with_defender_modifiers(attacker, defender, %{})
      reduced = damage_with_defender_modifiers(attacker, defender, %{subrace_demon: 25})

      assert_in_delta reduced / baseline, 0.75, 0.02
    end

    test "status and equipment resist for the same element family combine" do
      attacker = build(:player_combatant, weapon_element: :holy)
      clean = build(:player_combatant, unit_id: 1002, vit: 1)
      equipped = %{clean | equip_modifiers: %{{:subele, :holy} => 10}}

      baseline = damage_with_defender_modifiers(attacker, clean, %{})
      equip_only = damage_with_defender_modifiers(attacker, equipped, %{})
      combined = damage_with_defender_modifiers(attacker, equipped, %{subele_holy: 25})

      assert_in_delta equip_only / baseline, 0.90, 0.02
      assert_in_delta combined / baseline, 0.65, 0.02
      assert combined < equip_only
    end
  end

  describe "equipment non-critical rate" do
    setup do
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.0 end)
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)
      :ok
    end

    test "reaches the live player recipe, signed in Renewal and positive-only in classic" do
      attacker = player_with_weapon(100)

      attacker = %{
        attacker
        | combat_stats: %{
            attacker.combat_stats
            | max_weapon_damage: true,
              physical_attack: %{status_atk: 20, flat_atk: 15, mastery_atk: 0, str: 0, dex: 0}
          }
      }

      defender = build(:mob_combatant, def: 0, soft_def: 0)

      damage = fn rate ->
        rated = %{attacker | equip_modifiers: %{non_crit_atk_rate: rate}}
        {:ok, result} = DamageCalculator.calculate_damage(rated, defender, skip_crit: true)
        result.damage
      end

      assert damage.(0) == mode_value(175, 134)
      assert damage.(100) == mode_value(350, 269)
      assert damage.(-50) == mode_value(88, 134)
    end

    test "a skill declaring the ignore flag skips it only in Renewal" do
      attacker = player_with_weapon(100)

      attacker = %{
        attacker
        | equip_modifiers: %{non_crit_atk_rate: 100},
          combat_stats: %{
            attacker.combat_stats
            | max_weapon_damage: true,
              physical_attack: %{status_atk: 20, flat_atk: 15, mastery_atk: 0, str: 0, dex: 0}
          }
      }

      defender = build(:mob_combatant, def: 0, soft_def: 0)
      opts = [skill_id: 365, skip_crit: true, ignore_element: true]

      assert {:ok, result} = DamageCalculator.calculate_damage(attacker, defender, opts)
      assert result.damage == mode_value(175, 269)
    end
  end

  describe "scalar post-defense status ATK" do
    setup do
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.0 end)
      :ok
    end

    defp scalar_damage(attacker, opts) do
      defender = build(:mob_combatant, def: 0, soft_def: 0, vit: 0)
      opts = Keyword.merge([base_damage: 100, skip_crit: true], opts)
      {:ok, %{damage: damage}} = DamageCalculator.calculate_damage(attacker, defender, opts)
      damage
    end

    defp holding_post_defense_atk(unit_type, unit_id) do
      stub(ModifierCalculator, :get_battle_modifiers, fn
        ^unit_type, ^unit_id -> %{post_defense_atk: 50, post_defense_atk_excludes: [397]}
        _, _ -> %{}
      end)
    end

    test "a monster's hit adds its post-defense status ATK, except on an excluded skill" do
      attacker = build(:mob_combatant, unit_id: 2003)
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)
      plain = scalar_damage(attacker, skill_id: 5)
      holding_post_defense_atk(:mob, 2003)

      assert scalar_damage(attacker, skill_id: 5) == plain + 50
      assert scalar_damage(attacker, skill_id: 397) == plain
    end

    test "renewal adds the status ATK before the minimum, classic after it" do
      attacker = build(:mob_combatant, unit_id: 2003)
      defender = build(:mob_combatant, def: 0, soft_def: 200, vit: 200)
      opts = [base_damage: 10, skip_crit: true, skill_id: 5]

      damage = fn ->
        elem(DamageCalculator.calculate_damage(attacker, defender, opts), 1).damage
      end

      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)
      assert damage.() == 1

      holding_post_defense_atk(:mob, 2003)

      case GameMode.mode() do
        :renewal -> assert damage.() < 51
        :pre_renewal -> assert damage.() == 51
      end
    end

    test "an attack with nothing before DEF takes no post-defense ATK" do
      attacker = build(:mob_combatant, unit_id: 2003)
      holding_post_defense_atk(:mob, 2003)

      assert scalar_damage(attacker, base_damage: 0) == 0
    end

    @tag game_mode: :renewal
    test "renewal: a player's replaced-base hit adds its post-defense status ATK" do
      attacker = build(:player_combatant)
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)
      plain = scalar_damage(attacker, skill_id: 5)
      holding_post_defense_atk(:player, attacker.unit_id)

      assert scalar_damage(attacker, skill_id: 5) == plain + 50
    end
  end

  describe "scalar critical recipe" do
    setup do
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)
      :ok
    end

    test "a monster never crits, whatever its critical rate" do
      attacker = build(:mob_combatant, unit_id: 2002)
      attacker = put_in(attacker.combat_stats.critical_rate, 2_000)
      defender = build(:mob_combatant, luk: 0)

      assert {:ok, %{is_critical: false}} = DamageCalculator.calculate_damage(attacker, defender)
    end

    test "a skill without a critical flag never crits" do
      attacker = build(:player_combatant)
      attacker = put_in(attacker.combat_stats.critical_rate, 2_000)
      defender = build(:mob_combatant, luk: 0)
      opts = [skill_id: 5, base_damage: 100]

      assert {:ok, %{is_critical: false}} =
               DamageCalculator.calculate_damage(attacker, defender, opts)
    end

    @tag game_mode: :renewal
    test "renewal: a non-player critical uses max ATK times 14/10, then the critical multiplier" do
      attacker = build(:mob_combatant, unit_id: 2002, atk: 50, str: 10)
      defender = build(:mob_combatant, def: 0, soft_def: 0, vit: 0)

      # max ATK 60 + batk 15 = 75; x14/10 = 105; x1.4 in single precision = 147.
      assert {:ok, %{damage: 147, is_critical: true}} =
               DamageCalculator.calculate_damage(attacker, defender, force_crit: true)
    end

    @tag game_mode: :pre_renewal
    test "classic: a non-player critical uses max ATK, ignores DEF and has no multiplier" do
      attacker = build(:mob_combatant, unit_id: 2002, atk: 50, str: 10)
      defender = build(:mob_combatant, def: 60, soft_def: 30, vit: 80)

      # Attack2 defaults to Attack 50; classic adds no status ATK or critical multiplier.
      assert {:ok, %{damage: 50, is_critical: true}} =
               DamageCalculator.calculate_damage(attacker, defender, force_crit: true)
    end

    test "a non-player hit takes no weapon size modifier" do
      attacker = build(:mob_combatant, unit_id: 2002)
      attacker = put_in(attacker.weapon.type, :dagger)
      opts = [base_damage: 100, skip_crit: true, ignore_defense: true]

      damage = fn size ->
        defender = build(:mob_combatant, size: size, def: 0, soft_def: 0, vit: 0)
        {:ok, %{damage: damage}} = DamageCalculator.calculate_damage(attacker, defender, opts)
        damage
      end

      assert damage.(:large) == damage.(:small)
    end
  end

  describe "calculate_stave_crasher_damage/3" do
    setup do
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.0 end)
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)
      :ok
    end

    test "inserts MATK into the player weapon component or replaces the classic weapon base" do
      attacker = stave_caster(non_crit_atk_rate: 0)
      defender = build(:mob_combatant, def: 0, soft_def: 0)
      opts = [skill_id: 365, skip_crit: true]

      assert {:ok, plain} = DamageCalculator.calculate_damage(attacker, defender, opts)

      assert {:ok, stave} =
               DamageCalculator.calculate_stave_crasher_damage(
                 attacker,
                 defender,
                 [matk: 200] ++ opts
               )

      assert plain.damage == mode_value(187, 146)
      assert stave.damage == mode_value(387, 211)
    end

    test "the non-critical rate scales the classic MATK base but not the renewal recipe" do
      attacker = stave_caster(non_crit_atk_rate: 100)
      defender = build(:mob_combatant, def: 0, soft_def: 0)

      assert {:ok, %{damage: damage}} =
               DamageCalculator.calculate_stave_crasher_damage(attacker, defender,
                 matk: 200,
                 skill_id: 365,
                 skip_crit: true
               )

      assert damage == mode_value(387, 411)
    end

    test "classic Maximize Power takes the MATK maximum while renewal keeps the roll" do
      attacker = stave_caster(non_crit_atk_rate: 0)
      defender = build(:mob_combatant, def: 0, soft_def: 0)

      assert {:ok, %{damage: damage}} =
               DamageCalculator.calculate_stave_crasher_damage(attacker, defender,
                 matk: 150,
                 skill_id: 365,
                 skip_crit: true
               )

      assert damage == mode_value(337, 211)
    end

    @tag game_mode: :renewal
    test "an ordinary renewal monster hit gains nothing from the MATK insertion" do
      attacker = build(:mob_combatant, unit_id: 2002, atk: 100)
      defender = build(:mob_combatant, def: 0, soft_def: 0)
      opts = [skill_id: 365, skip_crit: true]

      :rand.seed(:exsss, {11, 12, 13})
      assert {:ok, plain} = DamageCalculator.calculate_damage(attacker, defender, opts)
      :rand.seed(:exsss, {11, 12, 13})

      assert {:ok, stave} =
               DamageCalculator.calculate_stave_crasher_damage(
                 attacker,
                 defender,
                 [matk: 200] ++ opts
               )

      assert stave.damage == plain.damage
    end

    @tag game_mode: :pre_renewal
    test "the classic MATK base still takes the ATK percent after the ratio" do
      attacker = stave_caster(non_crit_atk_rate: 0)
      mob = build(:mob_combatant, unit_id: 2002, atk: 100)
      defender = build(:mob_combatant, def: 0, soft_def: 0)

      stub(ModifierCalculator, :get_battle_modifiers, fn
        :player, 1001 -> %{atk_rate: 50}
        :mob, 2002 -> %{atk_rate: 50}
        _, _ -> %{}
      end)

      opts = [matk: 200, skill_id: 365, skip_crit: true]

      # The player's 211 is 200 at 150% = 300 (minimum soft DEF 299) plus its
      # refine and masteries; the monster's 199 becomes 300 - 1.
      assert {:ok, %{damage: 311}} =
               DamageCalculator.calculate_stave_crasher_damage(attacker, defender, opts)

      assert {:ok, %{damage: 299}} =
               DamageCalculator.calculate_stave_crasher_damage(mob, defender, opts)
    end

    @tag game_mode: :pre_renewal
    test "a classic monster's base is the MATK roll without its base ATK" do
      attacker = build(:mob_combatant, unit_id: 2002, atk: 100)
      defender = build(:mob_combatant, def: 0, soft_def: 0)

      assert {:ok, %{damage: damage}} =
               DamageCalculator.calculate_stave_crasher_damage(attacker, defender,
                 matk: 200,
                 skill_id: 365,
                 skip_crit: true
               )

      # 200 MATK base, minus the classic minimum soft DEF of 1.
      assert damage == 199
    end

    test "rejects a missing or negative MATK value" do
      attacker = stave_caster(non_crit_atk_rate: 0)
      defender = build(:mob_combatant)

      assert {:error, :invalid_matk} =
               DamageCalculator.calculate_stave_crasher_damage(attacker, defender, skill_id: 365)

      assert {:error, :invalid_matk} =
               DamageCalculator.calculate_stave_crasher_damage(attacker, defender,
                 matk: -1,
                 skill_id: 365
               )
    end
  end

  defp stave_caster(non_crit_atk_rate: rate) do
    attacker = player_with_weapon(100)

    %{
      attacker
      | right_hand: %{attacker.right_hand | refine_atk: 7},
        equip_modifiers: %{non_crit_atk_rate: rate},
        combat_stats: %{
          attacker.combat_stats
          | max_weapon_damage: true,
            matk: 200,
            matk_min: 100,
            matk_max: 200,
            physical_attack: %{
              status_atk: 20,
              flat_atk: 15,
              mastery_atk: 5,
              weapon_mastery_atk: 5,
              str: 0,
              dex: 0
            }
        }
    }
  end

  describe "running ratio" do
    setup do
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.0 end)
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(RaceModifiers, :player_race, fn -> :human end)

      stub(StatusStorage, :has_status?, fn
        :mob, 2002, :sc_fallen_angel -> true
        _, _, _ -> false
      end)

      %{
        mob: build(:mob_combatant, unit_id: 2002),
        defender: build(:mob_combatant, unit_id: 2001, def: 0, soft_def: 0)
      }
    end

    @tag game_mode: :renewal
    test "renewal multiplies the ATK percent and the status adds with the skill", ctx do
      holding(:mob, 2002, %{atk_rate: -25})
      opts = [base_damage: 1_000, skip_crit: true]
      tatami = [skill_id: 486, skill_ratio: {:running, &((&1 + 50) * 2)}]
      desperado = [skill_id: 516, skill_ratio: GsDesperado.skill_ratio(:mob, 2002, 10)]

      # Curse leaves a running 75: (75 + 50) * 2 = 250 and (75 + 450) * 2 = 1050.
      assert hit_damage(ctx.mob, ctx.defender, opts ++ tatami) == 2_500
      assert hit_damage(ctx.mob, ctx.defender, opts ++ desperado) == 10_500
    end

    @tag game_mode: :pre_renewal
    test "classic Fallen Angel doubles a party Over Thrust with Desperado", ctx do
      holding(:mob, 2002, %{skill_ratio: 5})

      opts = [
        base_damage: 1_000,
        skip_crit: true,
        skill_id: 516,
        skill_ratio: GsDesperado.skill_ratio(:mob, 2002, 10)
      ]

      # (100 + 5 + 450) * 2 = 1110% of 1000, less the minimum soft DEF of 1.
      assert hit_damage(ctx.mob, ctx.defender, opts) == 11_099
    end

    test "a player hit resolves the running ratio over the same adds", ctx do
      attacker =
        put_in(
          player_with_weapon(100),
          [Access.key(:combat_stats), Access.key(:max_weapon_damage)],
          true
        )

      holding(:player, 1001, %{skill_ratio: 5, atk_rate: -25})
      bash = [skip_crit: true, skill_id: 5]

      doubled =
        hit_damage(attacker, ctx.defender, [{:skill_ratio, {:running, &(&1 * 2)}} | bash])

      # Renewal (100 + 5 - 25) * 2 = 160 is a plain 180 with the adds; classic
      # (100 + 5) * 2 = 210 is a plain 205, and the ATK percent follows.
      plain = hit_damage(attacker, ctx.defender, [{:skill_ratio, mode_value(180, 205)} | bash])

      assert doubled == plain
      assert doubled == mode_value(192, 156)
    end

    @tag game_mode: :pre_renewal
    test "classic Acid Terror subtracts def2 from the base before the ratio", ctx do
      holding(:mob, 2002, %{skill_ratio: 5, atk_rate: -25})
      defender = build(:mob_combatant, unit_id: 2001, def: 50, soft_def: 7)
      opts = [base_damage: 1_000, skill_ratio: 300, skip_crit: true, skill_id: 230]

      # (1000 - 7) at 305% = 3028, at the 75% ATK percent = 2271; hard DEF is ignored.
      assert {:ok, %{damage: 2_271}} =
               DamageCalculator.calculate_damage_soft_defense_only(ctx.mob, defender, opts)
    end

    @tag game_mode: :pre_renewal
    test "classic Acid Terror takes the target's def2 without Divine Protection", ctx do
      demon = %{ctx.mob | race: :demon}
      defender = build(:player_combatant, base_level: 50, vit: 7)
      with_dp = %{defender | divine_protection_level: 5}
      opts = [base_damage: 1_000, skill_ratio: 300, skip_crit: true, skill_id: 230]

      assert {:ok, %{damage: plain}} =
               DamageCalculator.calculate_damage_soft_defense_only(demon, defender, opts)

      assert {:ok, %{damage: ^plain}} =
               DamageCalculator.calculate_damage_soft_defense_only(demon, with_dp, opts)
    end

    defp holding(unit_type, unit_id, modifiers) do
      stub(ModifierCalculator, :get_battle_modifiers, fn
        ^unit_type, ^unit_id -> modifiers
        _, _ -> %{}
      end)
    end

    defp hit_damage(attacker, defender, opts) do
      {:ok, %{damage: damage}} = DamageCalculator.calculate_damage(attacker, defender, opts)
      damage
    end
  end

  describe "skill mastery ATK bonus" do
    @describetag game_mode: :renewal

    setup do
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)
      :ok
    end

    test "joins the attack before the skill ratio and takes no element step" do
      attacker = put_in(player_with_weapon(100).combat_stats.max_weapon_damage, true)
      shuriken = [skip_crit: true, skill_id: 523, skill_ratio: 150]
      neutral = build(:mob_combatant, def: 0, soft_def: 0, element: {:neutral, 1})
      ghost = build(:mob_combatant, def: 0, soft_def: 0, element: {:ghost, 1})

      # 120 weapon ATK, 108 after neutral against Ghost 1 (90%): at 150%, the
      # unscaled +30 adds div((A + 30) * 150, 100) - div(A * 150, 100) = 45 to both.
      assert hit_damage(attacker, neutral, shuriken) == 180
      assert hit_damage(attacker, neutral, [{:mastery_atk_bonus, 30} | shuriken]) == 225
      assert hit_damage(attacker, ghost, shuriken) == 162
      assert hit_damage(attacker, ghost, [{:mastery_atk_bonus, 30} | shuriken]) == 207
    end
  end

  describe "post-element ATK" do
    @describetag game_mode: :pre_renewal

    setup do
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)

      target = &build(:mob_combatant, def: 0, soft_def: 0, element: &1)
      %{neutral: target.({:neutral, 1}), ghost: target.({:ghost, 1}), fire: target.({:fire, 1})}
    end

    test "a fled throw still deals its flat ATK, taken neutral", ctx do
      attacker = build(:player_combatant)
      shuriken = [skill_id: 523, post_element_atk: {80, :neutral}]
      kunai = [skill_id: 524, element: :water, post_element_atk: {90, :neutral}]

      # Throw Shuriken 10 with Shuriken Training 10 and a 10 ATK shuriken: 40 + 30 + 10;
      # neutral deals 25% to Ghost 1.
      assert fled_damage(attacker, ctx.neutral, shuriken) == 80
      assert fled_damage(attacker, ctx.ghost, shuriken) == 20

      # Three times a 30 ATK kunai per division; three divisions deliver 270 and 66.
      assert fled_damage(attacker, ctx.neutral, kunai) == 90
      assert fled_damage(attacker, ctx.ghost, kunai) == 22
    end

    test "a hit takes its own element, then the flat ATK and a neutral step on the whole",
         ctx do
      attacker = put_in(player_with_weapon(100).combat_stats.max_weapon_damage, true)
      plain = [skip_crit: true, skill_id: 524, element: :water]
      kunai = [{:post_element_atk, {90, :neutral}} | plain]

      # 99 after the minimum soft DEF. Water deals 100% to Ghost 1 and 150% to
      # Fire 1; neutral deals 25% and 100%.
      assert hit_damage(attacker, ctx.ghost, plain) == 99
      assert hit_damage(attacker, ctx.ghost, kunai) == div((99 + 90) * 25, 100)
      assert hit_damage(attacker, ctx.fire, plain) == 148
      assert hit_damage(attacker, ctx.fire, kunai) == 148 + 90
    end

    test "a monster's throw takes the neutral step with nothing to add", ctx do
      mob = build(:mob_combatant, unit_id: 2002)
      kunai = [base_damage: 1_000, skip_crit: true, skill_id: 524]

      # 999 after the minimum soft DEF, 25% neutral against Ghost 1, then 25% again.
      assert hit_damage(mob, ctx.ghost, kunai) == 249
      assert hit_damage(mob, ctx.ghost, [{:post_element_atk, {0, :neutral}} | kunai]) == 62
    end

    defp fled_damage(attacker, defender, opts) do
      {:ok, %{damage: damage}} = DamageCalculator.calculate_fled_damage(attacker, defender, opts)
      damage
    end
  end

  describe "splash divisor" do
    @describetag game_mode: :pre_renewal

    setup do
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)
      %{defender: build(:mob_combatant, def: 0, soft_def: 0)}
    end

    test "divides the base before the skill ratio on the player and the scalar path", ctx do
      player = put_in(player_with_weapon(100).combat_stats.max_weapon_damage, true)
      mob = build(:mob_combatant, unit_id: 2002)
      mob = %{mob | combat_stats: %{mob.combat_stats | atk: 0, atk_min: 100, atk_max: 100}}
      huuma = [skip_crit: true, skill_id: 525, skill_ratio: 900, splash_divisor: 3]

      # A 100 base split three ways: div(div(100, 3) * 900, 100) = 297, less the
      # minimum soft DEF of 1. Dividing after the ratio would leave 299.
      assert hit_damage(player, ctx.defender, huuma) == 296
      assert hit_damage(mob, ctx.defender, huuma) == 296
      # A mob ignores a shield base and still rolls its own.
      assert hit_damage(mob, ctx.defender, [shield_base: 999] ++ huuma) == 296
    end

    test "leaves a replaced base whole", ctx do
      player = put_in(player_with_weapon(100).combat_stats.max_weapon_damage, true)
      mob = build(:mob_combatant, unit_id: 2002)
      mob = %{mob | combat_stats: %{mob.combat_stats | atk: 0, atk_min: 100, atk_max: 100}}
      huuma = [skip_crit: true, skill_id: 525, skill_ratio: 900, splash_divisor: 3]

      # 100 at 900%, less the minimum soft DEF of 1.
      assert hit_damage(player, ctx.defender, [base_damage: 100] ++ huuma) == 899
      assert hit_damage(mob, ctx.defender, [base_damage: 100] ++ huuma) == 899
    end
  end

  describe "ignoring target cards" do
    setup do
      CombatTestHelper.stub_element_coefficient(fn _, _, _, _ -> 1.0 end)
      stub(SizeModifiers, :get_modifier, fn _, _, _ -> 100 end)
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)

      plain = build(:player_combatant, unit_id: 1002, vit: 0, agi: 0, base_level: 0)

      %{
        plain: plain,
        carded: %{plain | equip_modifiers: %{{:subrace, :human} => 20}},
        opts: [skip_crit: true, skill_id: 544]
      }
    end

    test "a player attacker skips the target's race card, every other step unchanged", ctx do
      attacker = put_in(player_with_weapon(100).combat_stats.max_weapon_damage, true)

      {:ok, %{damage: plain}} = DamageCalculator.calculate_damage(attacker, ctx.plain, ctx.opts)
      {:ok, %{damage: carded}} = DamageCalculator.calculate_damage(attacker, ctx.carded, ctx.opts)

      assert {:ok, %{damage: ^plain}} =
               DamageCalculator.calculate_damage_ignoring_target_cards(
                 attacker,
                 ctx.carded,
                 ctx.opts
               )

      # Renewal: a level 4 weapon's maximum is 100 + 20; the card cuts the weapon
      # component to 96; the soft DEF floor of 1 comes off both. Classic: 100, a
      # zero VIT DEF draw, then the card on the whole hit.
      assert {plain, carded} == mode_value({119, 95}, {100, 80})
    end

    test "a mob attacker keeps the target's race card", ctx do
      mob = build(:mob_combatant, unit_id: 2002, race: :human)
      mob = %{mob | combat_stats: %{mob.combat_stats | atk: 0, atk_min: 100, atk_max: 100}}

      {:ok, %{damage: plain}} = DamageCalculator.calculate_damage(mob, ctx.plain, ctx.opts)
      {:ok, %{damage: carded}} = DamageCalculator.calculate_damage(mob, ctx.carded, ctx.opts)

      assert {:ok, %{damage: ^carded}} =
               DamageCalculator.calculate_damage_ignoring_target_cards(mob, ctx.carded, ctx.opts)

      # The card takes a rounded-down 20% off the whole hit after DEF: renewal 99
      # loses 19, classic 100 loses 20.
      assert {plain, carded} == mode_value({99, 80}, {100, 80})
    end
  end

  defp mode_value(renewal, classic),
    do: if(GameMode.mode() == :renewal, do: renewal, else: classic)

  defp player_with_weapon(attack) do
    attacker =
      build(:player_combatant,
        str: 0,
        dex: 0,
        luk: 0,
        base_level: 0,
        weapon_type: :dagger
      )

    hand = build(:weapon_hand, base_atk: attack, weapon_level: 4)

    %{attacker | right_hand: hand, combat_stats: %{attacker.combat_stats | atk: attack}}
  end
end
