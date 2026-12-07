defmodule Aesir.ZoneServer.Mmo.Skills.Assassin.AsSonicblowTest do
  use ExUnit.Case, async: true
  use Mimic
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Net.SkillDamage
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Assassin.AsSonicblow
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.Stats.CurrentState
  alias Aesir.ZoneServer.Unit.Stats.DerivedStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :disable_delay
  setup :verify_on_exit!

  @caster_id 1000
  @target_id 2000
  @katar_id 1250
  @dagger_id 1201
  @both_hands 34
  @right_hand 2

  defp definition do
    Catalog.reload()
    {:ok, definition} = Catalog.by_id(136)
    definition
  end

  defp player(learned_skills \\ %{}, weapon_id \\ @katar_id, equip \\ @both_hands) do
    inventory = [%InventoryItem{nameid: weapon_id, amount: 1, equip: equip, identify: 1}]

    %PlayerState{
      character_id: @caster_id,
      stats: %Stats{
        combat_stats: %CombatStats{hit: 101},
        current_state: %CurrentState{hp: 100, sp: 100},
        derived_stats: %DerivedStats{max_hp: 100, max_sp: 100},
        progression: %PlayerProgression{learned_skills: learned_skills},
        equipment: Stats.equipment_from_inventory(inventory)
      }
    }
  end

  defp mob(id, hp, max_hp) do
    %MobState{
      instance_id: id,
      mob_id: 1002,
      mob_data: Aesir.TestMob.definition(element: {:neutral, 1}, race: :formless, modes: []),
      spawn_ref: nil,
      map_name: "sonic",
      x: 10,
      y: 10,
      hp: hp,
      sp: 100,
      spawned_at: 0
    }
    |> Aesir.TestMob.publish(max_hp: max_hp, max_sp: 100)
  end

  @tag game_mode: :renewal
  test "definition publishes one eight-display-hit Katar attack" do
    skill = definition()

    assert skill.max_level == 10
    assert skill.target_type == :target_enemy
    assert skill.range == 1
    assert skill.sp_cost == Enum.to_list(16..34//2)
    assert skill.cooldown == List.duplicate(1_000, 10)
    assert skill.hit_count == -8
    assert skill.require_weapon == [:katar]
    assert skill.requires == []
    assert AsSonicblow.__requires_declared__()
  end

  @tag game_mode: :pre_renewal
  test "classic trades the cooldown for a 2 second delay and stuns for 5 seconds" do
    skill = definition()

    assert skill.after_cast_delay == List.duplicate(2_000, 10)
    assert skill.cooldown == []
    assert skill.duration == List.duplicate(5_000, 10)
    assert skill.require_weapon == [:katar]
  end

  test "the katar is the engine's weapon requirement, not a skill check" do
    assert :ok = AsSonicblow.validate(player(), {:unit, @target_id}, 1, definition())

    dagger = player(%{}, @dagger_id, @right_hand)

    assert :ok = AsSonicblow.validate(dagger, {:unit, @target_id}, 1, definition())

    assert :ok =
             AsSonicblow.validate(mob(@caster_id, 100, 100), {:unit, @target_id}, 1, definition())
  end

  @tag game_mode: :renewal
  test "minimum level uses the strict below-half ratio and one mechanical hit" do
    caster = player()
    target = mob(@target_id, 49, 100)
    stub(TargetResolver, :resolve, fn @target_id -> {:ok, self(), target, :mob} end)

    expect(Combat, :execute_sonic_blow_attack, fn ^caster, @target_id, opts ->
      assert opts[:skill_ratio] == 450
      assert opts[:accelerated] == false
      assert opts[:hit_divisions] == -8
      assert opts[:skip_crit] == true
      assert opts[:notify_on_survive] == {self(), AsSonicblow, {:mob, @target_id, 1}}
      :ok
    end)

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_stun, opts ->
      assert opts[:val1] == 1
      assert opts[:duration] == 4_500
      assert opts[:success_rate] == 12
      assert opts[:caster_id] == @caster_id
      assert opts[:source_type] == :player
      refute Keyword.has_key?(opts, :bypass_resistance)
      :ok
    end)

    assert {:ok, ^caster} = AsSonicblow.cast(caster, {:unit, @target_id}, 1, definition())
    assert :ok = AsSonicblow.deferred({:mob, @target_id, 1}, caster)
  end

  @tag game_mode: :pre_renewal
  test "classic ignores low HP, folds Sonic Acceleration into the ratio, and stuns for 5 seconds" do
    caster = player()
    target = mob(@target_id, 49, 100)
    stub(TargetResolver, :resolve, fn @target_id -> {:ok, self(), target, :mob} end)

    expect(Combat, :execute_sonic_blow_attack, fn ^caster, @target_id, opts ->
      assert opts[:skill_ratio] == 350
      assert opts[:accelerated] == false
      assert opts[:acceleration] == %{hit_rate: 50, damage_rate: 100}
      assert opts[:notify_on_survive] == {self(), AsSonicblow, {:mob, @target_id, 1}}
      :ok
    end)

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_stun, opts ->
      assert opts[:val1] == 1
      assert opts[:duration] == 5_000
      assert opts[:success_rate] == 12
      :ok
    end)

    assert {:ok, ^caster} = AsSonicblow.cast(caster, {:unit, @target_id}, 1, definition())
    assert :ok = AsSonicblow.deferred({:mob, @target_id, 1}, caster)

    accelerated = player(%{1003 => 1})

    expect(Combat, :execute_sonic_blow_attack, fn ^accelerated, @target_id, opts ->
      assert opts[:skill_ratio] == 880
      assert opts[:accelerated] == true
      assert opts[:notify_on_survive] == {self(), AsSonicblow, {:mob, @target_id, 10}}
      :ok
    end)

    assert {:ok, ^accelerated} =
             AsSonicblow.cast(accelerated, {:unit, @target_id}, 10, definition())
  end

  @tag game_mode: :renewal
  test "exactly half HP does not receive the low-HP multiplier" do
    caster = player()
    target = mob(@target_id, 50, 100)
    stub(TargetResolver, :resolve, fn @target_id -> {:ok, self(), target, :mob} end)

    expect(Combat, :execute_sonic_blow_attack, fn ^caster, @target_id, opts ->
      assert opts[:skill_ratio] == 300
      assert opts[:notify_on_survive] == {self(), AsSonicblow, {:mob, @target_id, 1}}
      :ok
    end)

    reject(&StatusInterpreter.apply_status/4)
    assert {:ok, ^caster} = AsSonicblow.cast(caster, {:unit, @target_id}, 1, definition())
  end

  @tag game_mode: :renewal
  test "maximum level marks a granted player for exact final acceleration" do
    accel_id = 1003
    caster = player(%{accel_id => 1})
    target = mob(@target_id, 100, 100)
    stub(TargetResolver, :resolve, fn @target_id -> {:ok, self(), target, :mob} end)

    expect(Combat, :execute_sonic_blow_attack, fn ^caster, @target_id, opts ->
      assert opts[:skill_ratio] == 1_200
      assert opts[:accelerated] == true
      assert opts[:notify_on_survive] == {self(), AsSonicblow, {:mob, @target_id, 10}}
      :ok
    end)

    reject(&StatusInterpreter.apply_status/4)
    assert {:ok, ^caster} = AsSonicblow.cast(caster, {:unit, @target_id}, 10, definition())
  end

  @tag game_mode: :renewal
  test "mob Sonic Blow gets low-HP damage and Stun but never acceleration" do
    caster = mob(@caster_id, 100, 100)

    target = %PlayerState{
      character_id: @target_id,
      stats: %Stats{
        current_state: %CurrentState{hp: 49},
        derived_stats: %DerivedStats{max_hp: 100}
      }
    }

    stub(TargetResolver, :resolve, fn @target_id -> {:ok, self(), target, :player} end)

    expect(Combat, :execute_sonic_blow_attack, fn ^caster, @target_id, opts ->
      assert opts[:skill_ratio] == 1_800
      assert opts[:accelerated] == false
      assert opts[:notify_on_survive] == {self(), AsSonicblow, {:player, @target_id, 10}}
      :ok
    end)

    expect(StatusInterpreter, :apply_status, fn :player, @target_id, :sc_stun, opts ->
      assert opts[:val1] == 10
      assert opts[:success_rate] == 30
      assert opts[:source_type] == :mob
      :ok
    end)

    assert {:ok, ^caster} = AsSonicblow.cast(caster, {:unit, @target_id}, 10, definition())
    assert :ok = AsSonicblow.deferred({:player, @target_id, 10}, caster)
  end

  test "real combat boundary accelerates HIT and final damage once before the eight-way split" do
    caster = player(%{1003 => 1})
    attacker = combatant(@caster_id, :player, 101)
    target = combatant(@target_id, :mob, 0)
    target_state = mob(@target_id, 100, 100)
    test_pid = self()

    stub(PlayerState, :to_combatant, fn accelerated ->
      send(test_pid, {:accelerated_hit, accelerated.stats.combat_stats.hit})

      %{
        attacker
        | combat_stats: %{attacker.combat_stats | hit: accelerated.stats.combat_stats.hit}
      }
    end)

    stub(MobState, :to_combatant, fn ^target_state -> target end)

    stub(UnitRegistry, :get_unit, fn :mob, @target_id ->
      {:ok, {MobState, target_state, self()}}
    end)

    stub(SpatialIndex, :get_unit_position, fn :mob, @target_id -> {:ok, {10, 10, "sonic"}} end)
    stub(StatusInterpreter, :before_weapon_hit, fn :mob, @target_id, _info -> :continue end)

    expect(HitCalculations, :calculate_hit_result, fn attacker_stats, _target_stats ->
      assert attacker_stats.hit == 191
      :hit
    end)

    expect(DamageCalculator, :calculate_damage, fn passed_attacker, ^target, opts ->
      assert passed_attacker.combat_stats.hit == 191
      assert opts[:skill_ratio] == 300
      {:ok, %{damage: 101, is_critical: false}}
    end)

    reject(&DamageCalculator.calculate_secondary_hand_damage/3)
    stub(StatusInterpreter, :absorb_hit, fn :mob, @target_id, damage, _info -> {damage, :hit} end)

    expect(Broadcast, :to_in_range, fn _, _, _, _, %SkillDamage{} = packet ->
      send(test_pid, {:packet, packet})
      :ok
    end)

    expected_notice = {self(), AsSonicblow, {:mob, @target_id, 1}}

    assert :ok =
             Combat.execute_sonic_blow_attack(caster, @target_id,
               skill_id: 136,
               skill_level: 1,
               skill_ratio: 300,
               accelerated: true,
               hit_divisions: -8,
               skip_crit: true,
               skip_range: true,
               notify_on_survive: expected_notice
             )

    assert_received {:accelerated_hit, 191}
    assert_received {:packet, %SkillDamage{damage: 184, div: 8}}

    assert_received {:"$gen_cast",
                     {:combat,
                      {:apply_damage, 184, @caster_id, %{notify_on_survive: ^expected_notice}}}}
  end

  test "the cast skips Stun until a survival notice arrives" do
    caster = player()
    target = mob(@target_id, 100, 100)
    stub(TargetResolver, :resolve, fn @target_id -> {:ok, self(), target, :mob} end)

    expect(Combat, :execute_sonic_blow_attack, 2, fn ^caster, @target_id, opts ->
      assert opts[:notify_on_survive] == {self(), AsSonicblow, {:mob, @target_id, 1}}
      :ok
    end)

    reject(&StatusInterpreter.apply_status/4)
    assert {:ok, ^caster} = AsSonicblow.cast(caster, {:unit, @target_id}, 1, definition())
    assert {:ok, ^caster} = AsSonicblow.cast(caster, {:unit, @target_id}, 1, definition())
  end

  test "a survival notice rolls the Stun" do
    caster = player()
    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_stun, _opts -> :ok end)
    assert :ok = AsSonicblow.deferred({:mob, @target_id, 1}, caster)
  end

  defp combatant(unit_id, unit_type, hit) do
    Combatant.new!(%{
      unit_id: unit_id,
      unit_type: unit_type,
      base_stats: %{str: 1, agi: 1, vit: 1, int: 1, dex: 1, luk: 1},
      combat_stats: %{
        atk: 100,
        def: 0,
        hit: hit,
        flee: 0,
        perfect_dodge: 0,
        critical: 0,
        max_weapon_damage: true
      },
      progression: %{base_level: 1, job_level: 1},
      element: {:neutral, 1},
      race: :formless,
      size: :medium,
      weapon: %{type: :katar, element: :neutral, size: :medium},
      attack_range: 1,
      attack_delay_ms: 500,
      position: {10, 10},
      map_name: "sonic"
    })
  end
end
