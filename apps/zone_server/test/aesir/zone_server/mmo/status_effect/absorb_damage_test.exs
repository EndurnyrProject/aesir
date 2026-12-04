defmodule Aesir.ZoneServer.Mmo.StatusEffect.AbsorbDamageTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.DamageShared
  alias Aesir.ZoneServer.Mmo.Combat.HandedAttack
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage, as: SkillUnitStorage
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpecialEffect
  alias Aesir.ZoneServer.Unit.UnitRegistry

  defmodule PassThroughStatus do
    use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
      id: :sc_test_passthrough,
      no_dispel: false,
      no_clear_buff: false,
      properties: [:buff]
  end

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  describe "absorb_damage/4" do
    test "passes damage through unchanged with the default callback" do
      target_id = 1
      setup_player_mock(target_id)
      Registry.register_module(PassThroughStatus)
      :ok = Interpreter.apply_status(:player, target_id, :sc_test_passthrough)

      assert 100 = Interpreter.absorb_damage(:player, target_id, 100, %{dmg_type: :physical})
    end

    test "no active statuses returns the damage unchanged" do
      target_id = 4
      setup_player_mock(target_id)

      assert 77 = Interpreter.absorb_damage(:player, target_id, 77, %{dmg_type: :magic})
    end
  end

  describe "weapon-flagged misc" do
    test "Defending Aura reduces a long-range weapon-flagged hit" do
      target_id = 101
      setup_player_mock(target_id)
      :ok = Interpreter.apply_status(:player, target_id, :sc_defender, val1: 5)

      assert 10 =
               Interpreter.absorb_damage(:player, target_id, 50, %{
                 dmg_type: :misc,
                 weapon_flag?: true,
                 is_short: false,
                 skill_id: 152
               })
    end
  end

  describe "weapon-flagged misc interactions" do
    test "Adjustment and Defending Aura reduce in sequence, but plain misc and magic pass" do
      target_id = 102
      setup_player_mock(target_id)
      hit = %{dmg_type: :misc, weapon_flag?: true, is_short: false, skill_id: 152}
      :ok = Interpreter.apply_status(:player, target_id, :sc_adjustment)
      assert 40 = Interpreter.absorb_damage(:player, target_id, 50, hit)
      :ok = Interpreter.apply_status(:player, target_id, :sc_defender, val1: 5)
      assert 8 = Interpreter.absorb_damage(:player, target_id, 50, hit)

      assert 50 =
               Interpreter.absorb_damage(:player, target_id, 50, %{
                 dmg_type: :misc,
                 is_short: false,
                 skill_id: 526
               })

      assert 50 =
               Interpreter.absorb_damage(:player, target_id, 50, %{
                 dmg_type: :magic,
                 is_short: false,
                 skill_id: 19
               })
    end

    test "throw_zeny_shape_under_defender_test" do
      target_id = 108
      setup_player_mock(target_id)
      :ok = Interpreter.apply_status(:player, target_id, :sc_defender, val1: 5)

      assert 50 =
               Interpreter.absorb_damage(:player, target_id, 50, %{
                 dmg_type: :misc,
                 is_short: false,
                 skill_id: 526
               })
    end

    test "Guard and Parrying can stop a weapon-flagged hit, not plain misc or magic" do
      target_id = 103
      setup_player_mock(target_id)
      stub(SpecialEffect, :play, fn _, _, _ -> :ok end)
      hit = %{dmg_type: :misc, weapon_flag?: true, is_short: false, skill_id: 152}

      for status <- [:sc_autoguard, :sc_parrying] do
        :ok = Interpreter.apply_status(:player, target_id, status, val1: 10)
        :rand.seed(:exsss, {1, 1, 1})
        assert 0 = Interpreter.absorb_damage(:player, target_id, 50, hit)

        assert 50 =
                 Interpreter.absorb_damage(:player, target_id, 50, %{
                   dmg_type: :misc,
                   skill_id: 526
                 })

        assert 50 =
                 Interpreter.absorb_damage(:player, target_id, 50, %{
                   dmg_type: :magic,
                   skill_id: 19
                 })

        StatusStorage.remove_status(:player, target_id, status)
      end
    end

    test "Kyrie absorbs a weapon-flagged misc hit but not other misc or magic" do
      target_id = 104
      setup_player_mock(target_id)
      :ok = Interpreter.apply_status(:player, target_id, :sc_kyrie, val2: 1_000, val3: 5)

      assert 0 =
               Interpreter.absorb_damage(:player, target_id, 50, %{
                 dmg_type: :misc,
                 weapon_flag?: true,
                 skill_id: 526
               })

      assert 50 =
               Interpreter.absorb_damage(:player, target_id, 50, %{dmg_type: :misc, skill_id: 526})

      assert 50 =
               Interpreter.absorb_damage(:player, target_id, 50, %{dmg_type: :magic, skill_id: 19})
    end

    test "Energy Coat covers weapon-flagged misc in both modes and magic only in renewal" do
      target_id = 105
      pid = setup_player_mock(target_id, 100)
      stub(PlayerSession, :debit_energy_coat, fn ^pid, _generation, _ -> :ok end)
      :ok = Interpreter.apply_status(:player, target_id, :sc_energycoat)

      assert 35 =
               Interpreter.absorb_damage(:player, target_id, 50, %{
                 dmg_type: :misc,
                 weapon_flag?: true,
                 skill_id: 152
               })

      assert 50 =
               Interpreter.absorb_damage(:player, target_id, 50, %{dmg_type: :misc, skill_id: 526})

      expected = if GameMode.mode() == :renewal, do: 35, else: 50

      assert ^expected =
               Interpreter.absorb_damage(:player, target_id, 50, %{dmg_type: :magic, skill_id: 19})
    end

    test "Add ATK Damage raises only weapon hits" do
      target_id = 106
      setup_player_mock(target_id)
      :ok = StatusStorage.apply_status(:mob, 107, :sc_add_atk_damage, val1: 50)
      hit = %{dmg_type: :misc, weapon_flag?: true, skill_id: 152, attacker: {:mob, 107}}
      assert 75 = Interpreter.absorb_damage(:player, target_id, 50, hit)

      assert 50 =
               Interpreter.absorb_damage(:player, target_id, 50, %{
                 dmg_type: :misc,
                 skill_id: 526,
                 attacker: {:mob, 107}
               })

      assert 50 =
               Interpreter.absorb_damage(:player, target_id, 50, %{
                 dmg_type: :magic,
                 skill_id: 19,
                 attacker: {:mob, 107}
               })
    end
  end

  describe "dual-hand weapon swings" do
    test "Lex Aeterna doubles only the right hand, which consumes it" do
      target_id = 8
      target_pid = setup_player_mock(target_id)
      :ok = Interpreter.apply_status(:player, target_id, :sc_aeterna)

      expect(PlayerSession, :apply_damage, fn ^target_pid, 250, {:player, 99}, _metadata ->
        :ok
      end)

      {settled, :ok} = apply_swing(target_pid, target_id)

      assert settled.primary.damage == 200
      assert settled.secondary.damage == 50
      refute StatusStorage.has_status?(:player, target_id, :sc_aeterna)
    end

    test "Kyrie spends one hit and its shield per hand" do
      target_id = 9
      target_pid = setup_player_mock(target_id)

      :ok =
        Interpreter.apply_status(:player, target_id, :sc_kyrie, val2: 1_000, val3: 5)

      expect(PlayerSession, :apply_damage, fn ^target_pid, 0, {:player, 99}, _metadata -> :ok end)

      {settled, :ok} = apply_swing(target_pid, target_id)

      assert settled.primary.damage + settled.secondary.damage == 0

      assert %{state: %{shield_hp: 850, hits_remaining: 3}} =
               StatusStorage.get_status(:player, target_id, :sc_kyrie)
    end

    test "Energy Coat charges per hand, the left hand on the SP the right hand left" do
      target_id = 10
      target_pid = setup_player_mock(target_id, 81)
      :ok = Interpreter.apply_status(:player, target_id, :sc_energycoat)

      # 81/100 SP is the 80-99 band: the right hand pays 3 and keeps 70 of 100.
      # The 78 SP left is the 60-79 band: the left hand pays 2 and keeps 38 of 50.
      expect(PlayerSession, :debit_energy_coat, fn ^target_pid, _generation, 3 -> :ok end)
      expect(PlayerSession, :debit_energy_coat, fn ^target_pid, _generation, 2 -> :ok end)

      expect(PlayerSession, :apply_damage, fn ^target_pid, 108, {:player, 99}, _metadata ->
        :ok
      end)

      {settled, :ok} = apply_swing(target_pid, target_id)

      assert settled.primary.damage == 70
      assert settled.secondary.damage == 38
    end

    test "Safety Wall spends one hit and its shield per hand" do
      target_id = 11
      target_pid = setup_player_mock(target_id)
      start_safetywall(%{hits_remaining: 6, shield_hp: 9_500})

      :ok = Interpreter.apply_status(:player, target_id, :sc_safetywall, val2: 42)
      expect(PlayerSession, :apply_damage, fn ^target_pid, 0, {:player, 99}, _metadata -> :ok end)

      {settled, :ok} = apply_swing(target_pid, target_id)

      assert settled.primary.damage + settled.secondary.damage == 0

      assert %Group{state: %{hits_remaining: 4, shield_hp: 9_350}} =
               SkillUnitStorage.get(42)
    end

    test "a left hand stopped behind a right hand dealing more than 1 still deals 1" do
      target_id = 12
      target_pid = setup_player_mock(target_id)
      stub(SpecialEffect, :play, fn _unit, _effect, _area -> :ok end)
      :ok = StatusStorage.apply_status(:player, target_id, :sc_parrying, val1: 10)

      expect(PlayerSession, :apply_damage, fn ^target_pid, 101, {:player, 99}, _metadata ->
        :ok
      end)

      # Parrying 10 stops a roll of 50 or less: the right hand rolls 64, the left 42.
      :rand.seed(:exsss, {3, 3, 3})
      {settled, :ok} = apply_swing(target_pid, target_id)

      assert settled.primary.damage == 100
      assert settled.secondary.damage == 1
    end

    test "both hands stopped take the class of the last hand's blocker" do
      target_id = 13
      target_pid = setup_player_mock(target_id)
      stub(SpecialEffect, :play, fn _unit, _effect, _area -> :ok end)
      start_safetywall(%{hits_remaining: 1, shield_hp: 9_500})
      :ok = Interpreter.apply_status(:player, target_id, :sc_safetywall, val2: 42)
      :ok = Interpreter.apply_status(:player, target_id, :sc_autoguard, val1: 10)

      expect(PlayerSession, :apply_damage, fn ^target_pid, 0, {:player, 99}, metadata ->
        send(self(), {:delivered, metadata})
        :ok
      end)

      # Safety Wall blocks the right hand with its last hit; Guard 10 (30%)
      # then stops the left hand on a roll of 8, which makes the swing a miss.
      :rand.seed(:exsss, {1, 1, 1})
      {settled, :ok} = apply_swing(target_pid, target_id)

      assert settled.primary.damage + settled.secondary.damage == 0
      assert_received {:delivered, metadata}
      assert DamageShared.hit_class(metadata, 0, false) == :miss
    end
  end

  describe "Lex Aeterna absorb_damage" do
    test "a status tick passes through and leaves the mark for the next attack" do
      target_id = 31
      setup_player_mock(target_id)
      :ok = Interpreter.apply_status(:player, target_id, :sc_aeterna)

      assert 50 =
               Interpreter.absorb_damage(:player, target_id, 50, %{
                 dmg_type: :magic,
                 status_tick?: true
               })

      assert StatusStorage.has_status?(:player, target_id, :sc_aeterna)
      assert 200 = Interpreter.absorb_damage(:player, target_id, 100, %{dmg_type: :physical})
      refute StatusStorage.has_status?(:player, target_id, :sc_aeterna)
    end
  end

  describe "Kyrie absorb_damage" do
    test "blocks physical hits until hit budget exhausts, then expires" do
      target_id = 5
      setup_player_mock(target_id)

      :ok =
        Interpreter.apply_status(:player, target_id, :sc_kyrie, val2: 10_000, val3: 2)

      assert 0 = Interpreter.absorb_damage(:player, target_id, 100, %{dmg_type: :physical})
      assert StatusStorage.has_status?(:player, target_id, :sc_kyrie)

      assert 0 = Interpreter.absorb_damage(:player, target_id, 100, %{dmg_type: :physical})
      refute StatusStorage.has_status?(:player, target_id, :sc_kyrie)
    end

    test "expires when shield_hp is drained even before hits run out" do
      target_id = 6
      setup_player_mock(target_id)

      :ok = Interpreter.apply_status(:player, target_id, :sc_kyrie, val2: 50, val3: 10)

      assert 50 = Interpreter.absorb_damage(:player, target_id, 100, %{dmg_type: :physical})
      refute StatusStorage.has_status?(:player, target_id, :sc_kyrie)
    end

    test "passes magic hits through unchanged" do
      target_id = 7
      setup_player_mock(target_id)

      :ok = Interpreter.apply_status(:player, target_id, :sc_kyrie, val2: 10_000, val3: 5)

      assert 100 = Interpreter.absorb_damage(:player, target_id, 100, %{dmg_type: :magic})
      assert StatusStorage.has_status?(:player, target_id, :sc_kyrie)
    end
  end

  defp start_safetywall(state) do
    manager =
      start_supervised!({Manager, name: nil, schedule_tick: fn _pid, _interval -> :ok end})

    Process.put({Manager, :server}, manager)

    SkillUnitStorage.insert(%Group{
      group_id: 42,
      skill_id: 12,
      skill_name: :mg_safetywall,
      level: 5,
      caster_id: 2_000,
      caster_type: :player,
      map_name: "prontera",
      center: {100, 100},
      cells: [{100, 100}],
      next_tick_at: 0,
      expires_at: 0,
      interval: 1_000,
      state: state
    })
  end

  defp apply_swing(target_pid, target_id) do
    DamageApplication.apply_weapon_swing(
      :player,
      target_pid,
      target_id,
      %HandedAttack{
        primary: %{damage: 100, is_critical: false},
        secondary: %{damage: 50, is_critical: false},
        raw_total: 150,
        display_divisions: 1,
        outcome: :hit,
        primary_element: :neutral
      },
      %{
        dmg_type: :physical,
        is_short: true,
        element: :neutral,
        skill_id: nil,
        skill_level: nil,
        from_caster?: true
      },
      99
    )
  end

  defp setup_player_mock(player_id, sp \\ 80) do
    Mimic.copy(Aesir.ZoneServer.Mmo.StatusEffect.Resistance)
    Mimic.copy(UnitRegistry)

    player_pid = spawn(fn -> Process.sleep(:infinity) end)

    stub(UnitRegistry, :get_unit_info, fn _unit_type, _unit_id ->
      {:ok,
       %{
         unit_id: player_id,
         unit_type: :player,
         race: :human,
         element: :neutral,
         element_level: 1,
         boss_flag: false,
         size: :medium,
         stats: %{
           max_hp: 1000,
           max_sp: 100,
           hp: 800,
           sp: sp,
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

    player_state = %PlayerState{
      character_id: player_id,
      action_state: :idle,
      stats: %{current_state: %{hp: 800}}
    }

    stub(UnitRegistry, :get_unit, fn :player, ^player_id ->
      {:ok, {PlayerState, player_state, player_pid}}
    end)

    stub(Aesir.ZoneServer.Mmo.StatusEffect.Resistance, :roll_success, fn _ -> true end)
    player_pid
  end
end
