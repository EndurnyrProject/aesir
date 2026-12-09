defmodule Aesir.ZoneServer.Mmo.StatusInterpreterTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup

  alias Aesir.ZoneServer.Factory
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.DamageInputs
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.PropertyChecker
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  defmodule BlockedSkill do
    use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
      id: :sc_test_blocked_skill,
      no_dispel: false,
      no_clear_buff: false,
      blocked_skills: [42]
  end

  defmodule BlockedAllowedSkill do
    use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
      id: :sc_test_blocked_allowed_skill,
      no_dispel: false,
      no_clear_buff: false,
      properties: [:prevents_skills],
      allow_skills: [43],
      blocked_skills: [43]
  end

  setup :verify_on_exit!
  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    Registry.register_module(BlockedSkill)
    Registry.register_module(BlockedAllowedSkill)

    # Copy modules for mocking
    Mimic.copy(Aesir.ZoneServer.Mmo.StatusEffect.Resistance)
    Mimic.copy(UnitRegistry)
    Mimic.copy(Combat)

    # Use a test player ID
    player_id = :rand.uniform(100_000)

    # Mock UnitRegistry to return entity info
    stub(UnitRegistry, :get_unit_info, fn _unit_type, unit_id ->
      {:ok,
       %{
         unit_id: unit_id,
         unit_type: :player,
         race: :human,
         element: :neutral,
         element_level: 1,
         boss_flag: false,
         size: :medium,
         stats: %{
           max_hp: 1000,
           max_sp: 500,
           hp: 1000,
           sp: 500,
           level: 50,
           base_level: 50,
           str: 10,
           agi: 10,
           vit: 10,
           int: 10,
           dex: 10,
           luk: 10,
           mdef: 5
         }
       }}
    end)

    # Stub resistance roll to always succeed for predictable tests
    stub(Resistance, :roll_success, fn _success_rate -> true end)
    stub(Resistance, :roll_rate, fn _success_rate -> true end)

    # Stub combat damage dealing to avoid registry warnings
    stub(Combat, :deal_damage, fn _target_id, _damage, _element, _source_type -> :ok end)

    %{player_id: player_id}
  end

  describe "apply_status/9" do
    test "applying petrification starts its wait, not the petrified state", %{
      player_id: player_id
    } do
      assert :ok =
               Interpreter.apply_status(:player, player_id, :sc_stonewait,
                 val1: 1,
                 bypass_resistance: true
               )

      assert StatusStorage.has_status?(:player, player_id, :sc_stonewait)
      refute StatusStorage.has_status?(:player, player_id, :sc_stone)
    end

    test "applies freeze status with defense penalties", %{player_id: player_id} do
      assert :ok = Interpreter.apply_status(:player, player_id, :sc_freeze, val1: 1, tick: 5000)

      # Get modifiers
      modifiers = Interpreter.get_all_modifiers(:player, player_id)

      # Check for expected modifiers
      # Water element level 1
      assert modifiers[:element_override] == {:water, 1}

      assert DamageInputs.status_defense(
               Factory.build(:player_combatant,
                 unit_id: player_id,
                 combat_stats: %CombatStats{def: 100, soft_def: 100}
               )
             ) == {50, 100}

      assert modifiers[:mdef_rate] == 25
    end

    test "applies poison status with DoT configuration", %{player_id: player_id} do
      assert :ok = Interpreter.apply_status(:player, player_id, :sc_poison, val1: 5, tick: 60_000)

      status = StatusStorage.get_status(:player, player_id, :sc_poison)
      assert status != nil

      assert DamageInputs.status_defense(
               Factory.build(:player_combatant,
                 unit_id: player_id,
                 combat_stats: %CombatStats{def: 100, soft_def: 100}
               )
             ) == {100, 75}
    end

    test "applies curse status with stat penalties", %{player_id: player_id} do
      assert :ok = Interpreter.apply_status(:player, player_id, :sc_curse, val1: 1, tick: 30_000)

      modifiers = Interpreter.get_all_modifiers(:player, player_id)

      # LUK set to 0
      assert modifiers[:luk] == 0
      # ATK reduced by 25% (combined atk_rate)
      assert modifiers[:atk_rate] == -25
      # rAthena's movement speed recalculation applies a flat max(val, 300) slow for curse.
      assert modifiers[:movement_speed] == 300
    end

    test "applies stun status with action prevention flags", %{player_id: player_id} do
      assert :ok = Interpreter.apply_status(:player, player_id, :sc_stun, val1: 1, tick: 3000)

      # Stun has no modifiers, just flags
      modifiers = Interpreter.get_all_modifiers(:player, player_id)
      assert modifiers == %{}

      # Status should exist
      assert StatusStorage.has_status?(:player, player_id, :sc_stun)
    end

    test "applies blind status with accuracy penalties", %{player_id: player_id} do
      assert :ok = Interpreter.apply_status(:player, player_id, :sc_blind, val1: 1, tick: 30_000)

      modifiers = Interpreter.get_all_modifiers(:player, player_id)
      assert modifiers == %{blind_accuracy_rate: 25}
    end

    test "multiple statuses stack modifiers correctly", %{player_id: player_id} do
      # Apply multiple statuses
      assert :ok = Interpreter.apply_status(:player, player_id, :sc_curse, val1: 1, tick: 30_000)
      assert :ok = Interpreter.apply_status(:player, player_id, :sc_blind, val1: 1, tick: 30_000)

      # Get combined modifiers
      modifiers = Interpreter.get_all_modifiers(:player, player_id)

      # Both statuses should contribute
      # From curse (rAthena: set to 0, not -999)
      assert modifiers[:luk] == 0
      # Blind's percentage is consumed after the flat and rate accuracy bonuses.
      assert modifiers[:blind_accuracy_rate] == 25
      refute Map.has_key?(modifiers, :hit)
      refute Map.has_key?(modifiers, :flee)
    end
  end

  describe "remove_status/2" do
    test "removes status and clears modifiers", %{player_id: player_id} do
      # Apply status
      assert :ok = Interpreter.apply_status(:player, player_id, :sc_curse, val1: 1, tick: 30_000)
      assert StatusStorage.has_status?(:player, player_id, :sc_curse)

      # Remove status
      assert :ok = Interpreter.remove_status(:player, player_id, :sc_curse)
      refute StatusStorage.has_status?(:player, player_id, :sc_curse)

      # Modifiers should be cleared
      modifiers = Interpreter.get_all_modifiers(:player, player_id)
      assert modifiers == %{}
    end
  end

  describe "process_tick/2" do
    test "processes tick for poison status", %{player_id: player_id} do
      assert :ok = Interpreter.apply_status(:player, player_id, :sc_poison, val1: 5, tick: 60_000)

      # Process a tick
      assert :ok = Interpreter.process_tick(:player, player_id, :sc_poison)

      # Status should still exist (not expired)
      assert StatusStorage.has_status?(:player, player_id, :sc_poison)
    end

    test "a petrification wait running out starts the petrified state with the rest", %{
      player_id: player_id
    } do
      assert :ok =
               Interpreter.apply_status(:player, player_id, :sc_stonewait,
                 val1: 1,
                 duration: 17_000,
                 state: %{delay: 5_000},
                 bypass_resistance: true
               )

      wait = StatusStorage.get_status(:player, player_id, :sc_stonewait)
      assert wait.expires_at - wait.started_at == 5_000

      assert Interpreter.expire_status_if_current(:player, player_id, :sc_stonewait, wait)
      assert :ok = Interpreter.run_timeout(:player, player_id, :sc_stonewait, wait)

      stone = StatusStorage.get_status(:player, player_id, :sc_stone)
      refute StatusStorage.has_status?(:player, player_id, :sc_stonewait)
      assert stone.val3 == 12_000
      assert stone.expires_at - stone.started_at == 12_000
    end
  end

  describe "on_damage/2" do
    test "removes sleep status on damage", %{player_id: player_id} do
      assert :ok = Interpreter.apply_status(:player, player_id, :sc_sleep, val1: 1, tick: 30_000)
      assert StatusStorage.has_status?(:player, player_id, :sc_sleep)

      # Trigger damage event
      Interpreter.on_damage(:player, player_id, %{damage: 100, element: :neutral})

      # Sleep should be removed
      refute StatusStorage.has_status?(:player, player_id, :sc_sleep)
    end
  end

  describe "status properties" do
    test "correctly identifies debuffs" do
      assert Interpreter.debuff?(:sc_curse) == true
      assert Interpreter.debuff?(:sc_poison) == true
      assert Interpreter.debuff?(:sc_freeze) == true
    end

    test "correctly identifies buffs" do
      assert Interpreter.buff?(:sc_endure) == true
      assert Interpreter.buff?(:sc_hiding) == true
    end

    test "identifies movement prevention" do
      assert Interpreter.prevents_movement?(:sc_stone) == true
      assert Interpreter.prevents_movement?(:sc_freeze) == true
      assert Interpreter.prevents_movement?(:sc_stun) == true
      assert Interpreter.prevents_movement?(:sc_sleep) == true
    end

    test "identifies skill prevention" do
      assert Interpreter.prevents_skills?(:sc_stone) == true
      assert Interpreter.prevents_skills?(:sc_freeze) == true
      assert Interpreter.prevents_skills?(:sc_stun) == true
      assert Interpreter.prevents_skills?(:sc_silence) == true
    end

    test "identifies attack prevention" do
      assert Interpreter.prevents_attack?(:sc_stone) == true
      assert Interpreter.prevents_attack?(:sc_freeze) == true
      assert Interpreter.prevents_attack?(:sc_stun) == true
      assert Interpreter.prevents_attack?(:sc_sleep) == true
    end

    test "untargetable? reflects the :untargetable property" do
      assert PropertyChecker.untargetable?(:sc_trickdead) == true
      assert PropertyChecker.untargetable?(:sc_endure) == false
    end

    test "trick_dead declares the :untargetable property" do
      assert :untargetable in Interpreter.get_properties(:sc_trickdead)
    end
  end

  describe "unit-level action gates" do
    test "can_move? is false while a no_move status is active", %{player_id: player_id} do
      assert Interpreter.can_move?(:player, player_id) == true

      assert :ok = Interpreter.apply_status(:player, player_id, :sc_stun, val1: 1, tick: 3000)

      assert Interpreter.can_move?(:player, player_id) == false
    end

    test "can_attack? is false while a no_attack status is active", %{player_id: player_id} do
      assert Interpreter.can_attack?(:player, player_id) == true

      assert :ok = Interpreter.apply_status(:player, player_id, :sc_freeze, val1: 1, tick: 5000)

      assert Interpreter.can_attack?(:player, player_id) == false
    end

    test "can_use_skill? is false while a no_skill status is active", %{player_id: player_id} do
      assert Interpreter.can_use_skill?(:player, player_id) == true

      assert :ok =
               Interpreter.apply_status(:player, player_id, :sc_silence, val1: 1, tick: 30_000)

      assert Interpreter.can_use_skill?(:player, player_id) == false
    end

    test "can_use_skill?/3 lets sc_trickdead permit its own toggle skill", %{player_id: player_id} do
      assert :ok = Interpreter.apply_status(:player, player_id, :sc_trickdead)

      # Blanket skill use is blocked, but NV_TRICKDEAD (143) is exempt so the
      # player can recast it to stand back up.
      assert Interpreter.can_use_skill?(:player, player_id) == false
      assert Interpreter.can_use_skill?(:player, player_id, 143) == true
      assert Interpreter.can_use_skill?(:player, player_id, 89) == false
    end

    test "can_use_skill?/3 lets a hidden player begin only a skill usable while hidden",
         %{player_id: player_id} do
      :ok = StatusStorage.apply_status(:player, player_id, :sc_hiding)

      assert Interpreter.can_use_skill?(:player, player_id, 51)
      assert Interpreter.can_use_skill?(:player, player_id, 137)
      refute Interpreter.can_use_skill?(:player, player_id, 29)

      :ok = StatusStorage.apply_status(:mob, 77, :sc_hiding)
      assert Interpreter.can_use_skill?(:mob, 77, 29)
    end

    test "can_use_skill?/4 lets an item skill through casting locks and skill blocks only",
         %{player_id: player_id} do
      for status <- [:sc_silence, :sc_steelbody, :sc_ankle, :sc_stonewait] do
        :ok = StatusStorage.apply_status(:player, player_id, status)
        refute Interpreter.can_use_skill?(:player, player_id, 26)
        assert Interpreter.can_use_skill?(:player, player_id, 26, true), inspect(status)
        :ok = StatusStorage.remove_status(:player, player_id, status)
      end

      for status <- [:sc_stun, :sc_freeze, :sc_trickdead, :sc_hiding, :sc_auto_counter] do
        :ok = StatusStorage.apply_status(:player, player_id, status)
        refute Interpreter.can_use_skill?(:player, player_id, 26, true), inspect(status)
        :ok = StatusStorage.remove_status(:player, player_id, status)
      end
    end

    test "can_use_skill?/3 denies every skill during the Auto Counter stance",
         %{player_id: player_id} do
      :ok = StatusStorage.apply_status(:player, player_id, :sc_auto_counter)

      refute Interpreter.can_use_skill?(:player, player_id, 61)
      refute Interpreter.can_use_skill?(:player, player_id, 5)
    end

    test "can_use_skill?/3 denies only skills listed by a narrow block", %{player_id: player_id} do
      assert :ok = Interpreter.apply_status(:player, player_id, :sc_test_blocked_skill)

      refute Interpreter.can_use_skill?(:player, player_id, 42)
      assert Interpreter.can_use_skill?(:player, player_id, 43)
    end

    test "can_use_skill?/3 applies narrow blocks before broad allowlists", %{player_id: player_id} do
      assert :ok =
               Interpreter.apply_status(:player, player_id, :sc_test_blocked_allowed_skill)

      refute Interpreter.can_use_skill?(:player, player_id, 43)
      refute Interpreter.can_use_skill?(:player, player_id, 44)
    end

    test "targetable? is false while an untargetable status is active", %{player_id: player_id} do
      assert Interpreter.targetable?(:player, player_id) == true

      assert :ok = Interpreter.apply_status(:player, player_id, :sc_trickdead)

      assert Interpreter.targetable?(:player, player_id) == false
    end

    test "gates fold over multiple concurrent statuses", %{player_id: player_id} do
      assert :ok = Interpreter.apply_status(:player, player_id, :sc_blind, val1: 1, tick: 30_000)
      assert :ok = Interpreter.apply_status(:player, player_id, :sc_stun, val1: 1, tick: 3000)

      assert Interpreter.can_move?(:player, player_id) == false
      assert Interpreter.can_attack?(:player, player_id) == false
      assert Interpreter.can_use_skill?(:player, player_id) == false
    end

    test "gates use the :mob unit_type key", %{player_id: player_id} do
      assert Interpreter.can_move?(:mob, player_id) == true

      assert :ok = Interpreter.apply_status(:mob, player_id, :sc_freeze, val1: 1, tick: 5000)

      assert Interpreter.can_move?(:mob, player_id) == false
      assert Interpreter.can_attack?(:mob, player_id) == false
    end
  end

  describe "complex status effects" do
    test "arcane charge accumulates state", %{player_id: player_id} do
      assert :ok =
               Interpreter.apply_status(
                 :player,
                 player_id,
                 :sc_arcane_charge,
                 val1: 1,
                 tick: 60_000
               )

      # Check initial state
      status = StatusStorage.get_status(:player, player_id, :sc_arcane_charge)
      assert status.state[:charges] == 0

      # Modifiers should be based on charges
      modifiers = Interpreter.get_all_modifiers(:player, player_id)
      # 0 charges * 10
      assert modifiers[:matk] == 0
    end

    test "poison react tracks counters", %{player_id: player_id} do
      assert :ok =
               Interpreter.apply_status(
                 :player,
                 player_id,
                 :sc_poisonreact,
                 val1: 10,
                 tick: 120_000
               )

      status = StatusStorage.get_status(:player, player_id, :sc_poisonreact)
      assert status.state == %{level: 10, charges: 5, chance: 50, mode: :block}
    end

    test "deadly poison has conditional tick", %{player_id: player_id} do
      assert :ok =
               Interpreter.apply_status(:player, player_id, :sc_dpoison, val1: 1, tick: 60_000)

      modifiers = Interpreter.get_all_modifiers(:player, player_id)
      assert modifiers[:no_regen] == true

      assert DamageInputs.status_defense(
               Factory.build(:player_combatant,
                 unit_id: player_id,
                 combat_stats: %CombatStats{def: 100, soft_def: 100}
               )
             ) == {100, 75}
    end
  end
end
