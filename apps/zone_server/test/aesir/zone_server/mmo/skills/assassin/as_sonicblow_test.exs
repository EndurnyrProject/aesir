defmodule Aesir.ZoneServer.Mmo.Skills.Assassin.AsSonicblowTest do
  use ExUnit.Case, async: true
  use Mimic
  import Aesir.TestEtsSetup, only: [setup_ets_tables: 1]
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]
  import Aesir.ZoneServer.Factory, only: [build: 2]

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Net.SkillDamage
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Assassin.AsSonicblow
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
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
      assert ratio(opts) == 450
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
      assert ratio(opts) == 350
      assert opts[:accelerated] == false
      # Classic scales only the hit rate; the damage share is in the ratio.
      assert opts[:acceleration] == [hit_rate_bonus_pct: 50]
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
      assert ratio(opts) == 880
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
      assert ratio(opts) == 300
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
      assert ratio(opts) == 1_200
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
      assert ratio(opts) == 1_800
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

  # Sonic Acceleration leaves HIT at 101 and scales the hit rate left after the
  # target's flee by 90%. Its damage rate belongs to the calculation, so the 101
  # calculated here is only split: 8 hits of 12 make 96.
  test "real combat boundary passes the acceleration rates once before the eight-way split" do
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
      assert attacker_stats.hit == 101
      assert attacker_stats.skill_hit_rate_bonus_pct == 90
      :hit
    end)

    expect(DamageCalculator, :calculate_damage, fn passed_attacker, ^target, opts ->
      assert passed_attacker.combat_stats.hit == 101
      assert opts[:skill_ratio] == 300
      assert opts[:post_defense_rate] == 90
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

    assert_received {:accelerated_hit, 101}
    assert_received {:packet, %SkillDamage{damage: 96, div: 8}}

    assert_received {:"$gen_cast",
                     {:combat,
                      {:apply_damage, 96, @caster_id, %{notify_on_survive: ^expected_notice}}}}
  end

  test "Sonic Acceleration scales the hit rate left after flee, in the real combat path" do
    defender = combatant(@target_id, :mob, 0)
    defender = %{defender | combat_stats: %{defender.combat_stats | flee: 140}}
    target_state = mob(@target_id, 100, 100)
    test_pid = self()

    stub(PlayerState, :to_combatant, fn caster ->
      combatant(@caster_id, :player, caster.stats.combat_stats.hit)
    end)

    stub(MobState, :to_combatant, fn _target -> defender end)
    stub(TargetResolver, :resolve, fn _target -> {:ok, self(), target_state, :mob} end)

    stub(HitCalculations, :calculate_hit_result, fn attacker_stats, target_stats ->
      send(test_pid, {:rate, HitCalculations.calculate_hit_rate(attacker_stats, target_stats)})
      :miss
    end)

    rate = fn caster ->
      assert {:ok, ^caster} = AsSonicblow.cast(caster, {:unit, @target_id}, 1, definition())
      assert_received {:rate, rate}
      rate
    end

    # Renewal: 101 - 140 is -39, so 90% more of it stays at the 5% floor.
    # Classic: 80 + 101 - 140 is 41, plus 50% is 61.
    {plain, accelerated} = if GameMode.mode() == :renewal, do: {5, 5}, else: {41, 61}
    assert rate.(player()) == plain
    assert rate.(player(%{1003 => 1})) == accelerated
  end

  @tag game_mode: :renewal
  test "below half HP the whole running ratio grows by half" do
    opts = attack_opts(player(), mob(@target_id, 49, 100), :mob, 10)

    # Over Thrust's 25 points: 125 + 1100 = 1225, plus 612.
    assert ratio(opts, 125) == 1_837
  end

  @tag game_mode: :pre_renewal
  test "classic Sonic Acceleration grows the whole running ratio by a tenth" do
    opts = attack_opts(player(%{1003 => 1}), mob(@target_id, 100, 100), :mob, 10)

    # Over Thrust's 25 points: 125 + 700 = 825, plus 82.
    assert ratio(opts, 125) == 907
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

  @tag game_mode: :renewal
  test "half of an odd max HP rounds down, and a Homunculus has its own" do
    assert ratio_against(mob(@target_id, 50, 101), :mob) == 300
    assert ratio_against(mob(@target_id, 49, 101), :mob) == 450

    assert ratio_against(build(:homunculus_state, hp: 49, max_hp: 100), :homunculus) == 450
    assert ratio_against(build(:homunculus_state, hp: 50, max_hp: 100), :homunculus) == 300
  end

  test "an Ice Wall cell has no HP share to be below" do
    # Level 1: 200 + 100 in renewal, 300 + 50 in classic.
    expected = if GameMode.mode() == :renewal, do: 300, else: 350
    assert ratio_against(build(:skill_unit_cell, hp: 1, max_hp: 100), :skill_unit) == expected
  end

  describe "under the Assassin link" do
    setup :setup_ets_tables

    setup do
      :ok =
        StatusStorage.apply_status(:player, @caster_id, :sc_spirit,
          val1: 5,
          val2: SoulLink.skill_id(:assassin)
        )
    end

    test "damage grows by 100%, by 25% on GvG maps and still by 100% on battlegrounds" do
      assert damage_rate(on_map(player(), nil)) == 100

      # A castle counts whether or not the siege runs.
      for flag <- [:gvg, :gvg_castle, :gvg_te, :gvg_te_castle] do
        assert damage_rate(on_map(player(), flag)) == 25
      end

      for flag <- [:battleground, :pvp, :gvg_dungeon] do
        assert damage_rate(on_map(player(), flag)) == 100
      end
    end

    test "the Stun chance doubles except on GvG and battleground maps" do
      assert stun_rate(on_map(player(), nil), 10) == 60
      assert stun_rate(on_map(player(), nil), 1) == 24
      assert stun_rate(on_map(player(), :pvp), 10) == 60

      for flag <- [:gvg, :gvg_castle, :gvg_te, :gvg_te_castle, :battleground] do
        assert stun_rate(on_map(player(), flag), 10) == 30
      end
    end

    test "the Stun reads the target's map when the caster left it since the hit" do
      :ok = MapFlags.set_runtime("castle_map", :gvg_castle, true)
      target = %{mob(@target_id, 100, 100) | map_name: "castle_map"}
      :ok = UnitRegistry.register_unit(:mob, @target_id, MobState, target, self())

      assert stun_rate(on_map(player(), nil), 10) == 30
    end

    test "a monster with the linked player's ID and an unlinked player change nothing" do
      for caster <- [mob(@caster_id, 100, 100), %{player() | character_id: @caster_id + 1}] do
        assert damage_rate(on_map(caster, nil)) == 0
        assert stun_rate(on_map(caster, nil), 10) == 30
      end
    end
  end

  test "another link changes nothing" do
    setup_ets_tables(%{})

    :ok =
      StatusStorage.apply_status(:player, @caster_id, :sc_spirit,
        val1: 5,
        val2: SoulLink.skill_id(:crusader)
      )

    assert damage_rate(on_map(player(), nil)) == 0
    assert stun_rate(on_map(player(), nil), 10) == 30
  end

  defp on_map(caster, nil), do: %{caster | map_name: "plain_map"}

  defp on_map(caster, flag) do
    :ok = MapFlags.set_runtime("#{flag}_map", flag, true)
    %{caster | map_name: "#{flag}_map"}
  end

  defp ratio_against(target, type), do: ratio(attack_opts(player(), target, type))

  # The ratio once the status stages built `running` from 100.
  defp ratio(opts, running \\ 100) do
    assert {:running, ratio} = opts[:skill_ratio]
    ratio.(running)
  end

  defp damage_rate(caster),
    do: attack_opts(caster, mob(@target_id, 100, 100), :mob)[:status_damage_rate]

  defp attack_opts(caster, target, type, level \\ 1) do
    test_pid = self()
    stub(TargetResolver, :resolve, fn @target_id -> {:ok, self(), target, type} end)

    expect(Combat, :execute_sonic_blow_attack, fn ^caster, @target_id, opts ->
      send(test_pid, {:attack, opts})
      :ok
    end)

    assert {:ok, ^caster} = AsSonicblow.cast(caster, {:unit, @target_id}, level, definition())
    assert_received {:attack, opts}
    opts
  end

  defp stun_rate(caster, level) do
    test_pid = self()

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_stun, opts ->
      send(test_pid, {:stun, opts[:success_rate]})
      :ok
    end)

    assert :ok = AsSonicblow.deferred({:mob, @target_id, level}, caster)
    assert_received {:stun, rate}
    rate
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
