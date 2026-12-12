defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.ComboTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo, as: Combo
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Cell
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :set_mimic_from_context

  test "arms a stance from a normal attack on a targetable trap" do
    player =
      build(:player_state,
        stats: %{
          combat_stats: %CombatStats{atk: 50, hit: 200},
          derived_stats: %{aspd: 170},
          progression: %{base_level: 20, job_level: 20}
        }
      )

    cell =
      build(:skill_unit_cell,
        group_id: 1,
        map_name: player.map_name,
        x: player.x + 1,
        y: player.y,
        hp: 100,
        max_hp: 100,
        flags: Cell.targetable(),
        state: %{trap_target: true}
      )

    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    :ok = StatusStorage.apply_status(:player, player.character_id, :sc_readystorm)
    stub(TargetResolver, :resolve, fn _ref -> {:ok, self(), cell, :skill_unit} end)
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)

    stub(DamageCalculator, :calculate_damage, fn _, _, _ ->
      {:ok, %{damage: 20, is_critical: false}}
    end)

    stub(DamageApplication, :damage_skill_unit, fn _, _, _, _ ->
      :rand.seed(:exsss, {1, 1, 1})
      :ok
    end)

    assert {:ok, %{taekwon_combo: %Combo{skill_id: 413}}} =
             Combat.execute_attack(
               player.stats,
               player,
               {:skill_unit, cell.cell_id},
               &Function.identity/1
             )
  end

  test "arms the stance deadline and delays attacks without delaying walking" do
    player = build(:player_state, stats: %{base_stats: %{agi: 20, dex: 30}})
    StatusStorage.apply_status(:player, player.character_id, :sc_readystorm)
    :rand.seed(:exsss, {1, 1, 1})

    updated = Combo.open_from_swing(player, :block, 100)

    assert updated.attack_lock_until == 2_260
    assert updated.walk_delay_until == player.walk_delay_until
  end

  test "rolls the four held stances in order and stops at first success" do
    player = build(:player_state)

    for status <- [:sc_readystorm, :sc_readydown, :sc_readyturn, :sc_readycounter] do
      :ok = StatusStorage.apply_status(:player, player.character_id, status)
    end

    # First roll succeeds; the remaining stances do not draw.
    :rand.seed(:exsss, {1, 1, 1})
    first = Combo.open_from_swing(player, :hit, 100)
    assert first.taekwon_combo.skill_id == 413
    assert :rand.uniform(100) == 50

    # The first three fail, the 20% Counter roll succeeds.
    :rand.seed(:exsss, {25, 1, 1})
    next = Combo.open_from_swing(first, :block, 500)
    assert next.taekwon_combo.skill_id == 419
    assert Combo.expire(next, first.taekwon_combo.generation) == next
    assert Combo.expire(next, next.taekwon_combo.generation).taekwon_combo == nil
  end

  test "a miss does not roll or reset an existing window" do
    player = build(:player_state)
    :ok = StatusStorage.apply_status(:player, player.character_id, :sc_readystorm)
    :rand.seed(:exsss, {1, 1, 1})

    assert Combo.open_from_swing(player, :miss, 100) == player
    assert :rand.uniform(100) == 8
  end

  test "a hit that lands after the attacker dies cannot open a stance" do
    player = build(:player_state, action_state: :dead, stats: %{current_state: %{hp: 0}})
    :ok = StatusStorage.apply_status(:player, player.character_id, :sc_readystorm)
    :rand.seed(:exsss, {1, 1, 1})

    assert Combo.open_from_swing(player, :hit, 100) == player
    assert :rand.uniform(100) == 8
  end

  test "only the matching kick opens against the current attack target" do
    player = build(:player_state, stats: %{derived_stats: %{aspd: 170}})
    :ok = StatusStorage.apply_status(:player, player.character_id, :sc_readystorm)
    :rand.seed(:exsss, {1, 1, 1})
    armed = Combo.open_from_swing(player, :hit, 100)

    assert {{:unit, {:mob, 23}}, ^armed, :allow} =
             Combo.resolve_follow_up(armed, 413, :self, {:mob, 23}, 200)

    assert {:self, refused, :refuse} = Combo.resolve_follow_up(armed, 415, :self, nil, 200)
    assert refused.taekwon_combo == nil
    assert refused.attack_lock_until == 500
    assert refused.stats.current_state.sp == player.stats.current_state.sp
  end
end
