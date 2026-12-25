defmodule Aesir.ZoneServer.Mmo.Combat.StatusDefOrderTest do
  use ExUnit.Case, async: true

  import Mimic
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.DamageInputs
  alias Aesir.ZoneServer.Mmo.Homunculus.Stats, as: HomunculusStats
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup {Aesir.TestEtsSetup, :setup_ets_tables}

  test "Poison truncates soft DEF before Provoke takes its share" do
    target = build(:player_combatant, unit_id: 481)
    target = %{target | combat_stats: %{target.combat_stats | def: 7, soft_def: 7}}
    :ok = StatusStorage.apply_status(:player, 481, :sc_poison, val1: 1)
    assert DamageInputs.status_defense(target) == {7, 5}
    :ok = StatusStorage.apply_status(:player, 481, :sc_provoke, val3: 30)
    assert DamageInputs.status_defense(target) == {7, 4}
  end

  test "a homunculus gains its VIT hard DEF after the status DEF steps" do
    homunculus = homunculus_with_vit_status(1_001)

    :ok = StatusStorage.apply_status(:homunculus, homunculus.unit_id, :sc_poison, val1: 1)
    # Base DEF 40 is poisoned to 30 before the +40 VIT status adds its +8.
    assert {38, _soft} = DamageInputs.status_defense(homunculus)
  end

  test "a homunculus loses Divest Shield's share after Poison, before its VIT hard DEF" do
    homunculus = homunculus_with_vit_status(1_002)

    :ok = StatusStorage.apply_status(:homunculus, homunculus.unit_id, :sc_poison, val1: 1)
    :ok = StatusStorage.apply_status(:homunculus, homunculus.unit_id, :sc_stripshield, val1: 1)
    # Base DEF 40 is poisoned to 30, Divest Shield takes 4, then the VIT status's +8.
    assert {34, _soft} = DamageInputs.status_defense(homunculus)
  end

  @tag game_mode: :pre_renewal
  test "Acid Terror subtracts poisoned soft defense from the base without rolling" do
    player = build(:player_state, character_id: 481, stats: %{combat_stats: %CombatStats{}})
    :ok = UnitRegistry.register_player(player, self())
    target = build(:player_combatant, unit_id: 481, vit: 7)
    :ok = StatusStorage.apply_status(:player, 481, :sc_poison, val1: 1)

    assert {:ok, %{damage: 2_985}} =
             DamageCalculator.calculate_damage_soft_defense_only(build(:mob_combatant), target,
               base_damage: 1_000,
               skill_ratio: 300,
               skip_crit: true,
               skill_id: 230
             )
  end

  @tag game_mode: :pre_renewal
  test "a nonzero ignored hit prepares VIT once; a zero attack skips the draw" do
    target = build(:mob_combatant, soft_def: 80)
    attacker = build(:player_combatant, right_hand: build(:weapon_hand))

    stub(:rand, :uniform, fn
      16 ->
        send(self(), :vit_roll)
        1

      _ ->
        1
    end)

    for opts <- [[base_damage: 80], [], [force_crit: true]] do
      assert {:ok, _} = DamageCalculator.calculate_damage_ignoring_defense(attacker, target, opts)
      assert_received :vit_roll
      refute_received :vit_roll
    end

    dual = %{attacker | left_hand: build(:weapon_hand, slot: :left_hand)}

    assert {:ok, %{left_components: staged}} =
             DamageCalculator.calculate_damage(dual, target, skip_crit: true)

    assert_received :vit_roll

    assert {:ok, _} =
             DamageCalculator.calculate_secondary_hand_damage(dual, target,
               left_components: staged,
               skip_crit: true
             )

    refute_received :vit_roll

    for opts <- [[base_damage: 0], [skill_ratio: 0]] do
      assert {:ok, _} = DamageCalculator.calculate_damage_ignoring_defense(attacker, target, opts)
      refute_received :vit_roll
    end
  end

  @tag game_mode: :pre_renewal
  test "a replaced-base skill shares its VIT draw with the Magnum Break share" do
    target = build(:mob_combatant, soft_def: 80)
    attacker = build(:player_combatant, right_hand: build(:weapon_hand))

    stub(ModifierCalculator, :get_battle_modifiers, fn
      :player, _id -> %{{:pseudo_element_atk, :fire} => 20}
      _type, _id -> %{}
    end)

    stub(:rand, :uniform, fn
      16 ->
        send(self(), :vit_roll)
        1

      _ ->
        1
    end)

    opts = [skill_id: 5, base_damage: 500, skip_crit: true]

    for calculate <- [
          &DamageCalculator.calculate_damage/3,
          &DamageCalculator.calculate_damage_ignoring_defense/3
        ] do
      assert {:ok, _} = calculate.(attacker, target, opts)
      assert_received :vit_roll
      refute_received :vit_roll
    end
  end

  test "equipment ignores the truncated share of both defenses before the VIT roll" do
    attacker = build(:player_combatant, equip_modifiers: %{{:ignore_def_race, :all} => 25})
    target = build(:player_combatant, unit_id: 481, vit: 7)
    target = %{target | combat_stats: %{target.combat_stats | def: 7, soft_def: 7}}
    :ok = StatusStorage.apply_status(:player, 481, :sc_poison, val1: 1)
    # Soft 7 -> 5 -> 4. With classic variance 4 contributes 1 + 0 + 2.
    expected = if GameMode.mode() == :renewal, do: {6, 4}, else: {6, 3}

    assert DamageInputs.physical_defense(
             target,
             attacker,
             :apply_status_def,
             :apply_equipment_def_ignore
           ) == expected
  end

  @tag game_mode: :renewal
  test "a weapon's DEF-ignore flag skips DEF for one hand, while the rate serves both" do
    stub(:rand, :uniform, fn _ -> 1 end)
    defended = build(:mob_combatant, def: 50, soft_def: 30)
    bare = build(:mob_combatant, def: 0, soft_def: 0)

    dual =
      build(:player_combatant,
        right_hand: build(:weapon_hand),
        left_hand: build(:weapon_hand, slot: :left_hand)
      )

    hands = fn attacker, target ->
      {:ok, right} = DamageCalculator.calculate_damage(attacker, target, skip_crit: true)

      {:ok, left} =
        DamageCalculator.calculate_secondary_hand_damage(attacker, target,
          left_components: right.left_components,
          skip_crit: true
        )

      {right.damage, left.damage}
    end

    {right_bare, left_bare} = hands.(dual, bare)
    {_right, left_defended} = hands.(dual, defended)
    assert left_defended < left_bare

    # A dual-wield left weapon's flag moves to the right hand.
    flagged = %{dual | equip_modifiers: %{{:left_ignore_def_race_flag, :all} => 1}}
    assert hands.(flagged, defended) == {right_bare, left_defended}

    rated = %{dual | equip_modifiers: %{{:ignore_def_race, :all} => 100}}
    assert hands.(rated, defended) == {right_bare, left_bare}
  end

  test "Divine Protection against a demon monster joins after status reductions and variance" do
    attacker = build(:mob_combatant, race: :demon)
    target = build(:player_combatant, unit_id: 481, base_level: 50, vit: 7)

    target = %{
      target
      | divine_protection_level: 5,
        combat_stats: %{target.combat_stats | soft_def: 7}
    }

    :ok = StatusStorage.apply_status(:player, 481, :sc_dpoison, val1: 1)
    :ok = StatusStorage.apply_status(:player, 481, :sc_poison, val1: 1)
    expected = if GameMode.mode() == :renewal, do: 30, else: 28

    assert {_, ^expected} =
             DamageInputs.physical_defense(
               target,
               attacker,
               :apply_status_def,
               :omit_equipment_def_ignore
             )

    assert {_, unprotected} =
             DamageInputs.physical_defense(
               target,
               %{attacker | unit_type: :homunculus},
               :apply_status_def,
               :omit_equipment_def_ignore
             )

    assert unprotected == expected - 25
  end

  test "Eske rounds hard defense down and subtracts a rounded soft share before Provoke" do
    mob = build(:mob_state, instance_id: 1_003)
    base = %{mob.base | def: 23, def2: 19}
    mob = %{mob | base: base}

    for {status, attrs} <- [
          sc_concentration: [val4: 25],
          sc_ske: [val1: 1],
          sc_provoke: [val3: 30]
        ] do
      :ok = StatusStorage.apply_status(:mob, mob.instance_id, status, attrs)
    end

    entries = StatusStorage.get_unit_statuses(:mob, mob.instance_id)
    result = Aesir.ZoneServer.Unit.Mob.Stats.recalculate(mob, entries, ["Def", "Def2"])
    assert result.def == 7
    assert result.def2 == if(GameMode.mode() == :renewal, do: 7, else: 6)
  end

  test "Eska's renewal defense joins before Angelus without increasing the VIT share" do
    homunculus = homunculus_with_vit_status(1_004)
    :ok = StatusStorage.apply_status(:homunculus, homunculus.unit_id, :sc_angelus, val2: 50)
    {_, soft} = DamageInputs.status_defense(homunculus)
    :ok = StatusStorage.apply_status(:homunculus, homunculus.unit_id, :sc_ska, val1: 1)
    {_, with_eska} = DamageInputs.status_defense(homunculus)

    homunculus_state = build(:homunculus_state, world_gid: homunculus.unit_id)
    held = StatusStorage.get_unit_statuses(:homunculus, homunculus.unit_id)
    assert HomunculusStats.recompute(homunculus_state, %{}, held).combat_stats.soft_mdef == 90
    assert with_eska - soft == if(GameMode.mode() == :renewal, do: 80, else: 0)
  end

  @tag game_mode: :pre_renewal
  test "Eska changes the non-player soft defense roll to a band of ninety" do
    mob = build(:mob_combatant, unit_id: 1_005, def: 0, soft_def: 22)
    :ok = StatusStorage.apply_status(:mob, mob.unit_id, :sc_ska, val1: 1)
    stub(:rand, :uniform, fn 90 -> 90 end)

    assert DamageInputs.physical_defense(mob, nil, :apply_status_def, :omit_equipment_def_ignore) ==
             {0, 111}
  end

  # A homunculus with base DEF 40 holding a +40 VIT status, which its hard DEF
  # gains as a fifth (+8).
  defp homunculus_with_vit_status(gid) do
    :ok = StatusStorage.apply_status(:homunculus, gid, :sc_incallstatus, val1: 40)

    :homunculus_state
    |> build(world_gid: gid)
    |> HomunculusStats.recompute(
      %{def: 40},
      StatusStorage.get_unit_statuses(:homunculus, gid)
    )
    |> HomunculusState.to_combatant()
  end
end
