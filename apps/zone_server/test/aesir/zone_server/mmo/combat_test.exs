defmodule Aesir.ZoneServer.Mmo.CombatTest do
  use ExUnit.Case, async: true
  use Mimic
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]
  setup :set_mimic_from_context
  setup :disable_delay
  import ExUnit.CaptureLog
  import Aesir.ZoneServer.Factory
  import Aesir.TestEtsSetup, only: [setup_ets_tables: 1]

  alias Aesir.Net.DamageDealt
  alias Aesir.Net.SkillDamage
  alias Aesir.ZoneServer.CombatTestHelper
  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.AutoAttack
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.EquipBreak
  alias Aesir.ZoneServer.Mmo.Combat.EquipComa
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Combat.HpDrain
  alias Aesir.ZoneServer.Mmo.Combat.OnHitEffects
  alias Aesir.ZoneServer.Mmo.Skill.Passives
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats, as: PlayerStats
  alias Aesir.ZoneServer.Unit.Player.Stats.Equipment
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression
  alias Aesir.ZoneServer.Unit.Player.WeaponHand
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.BaseStats
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.Stats.CurrentState
  alias Aesir.ZoneServer.Unit.Stats.DerivedStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :verify_on_exit!

  # Equipment breaks are resolved on every confirmed player weapon hit. Default
  # every test to "nothing breaks" so the existing attack assertions are
  # unaffected; the break describe below overrides this with real decisions.
  setup do
    stub(EquipBreak, :resolve, fn _attacker, _target -> [] end)
    stub(EquipComa, :trigger?, fn _attacker, _target -> false end)
    :ok
  end

  defmodule FakeUnit do
    @moduledoc false
    defstruct [:combatant, :stats, :x, :y]

    def to_combatant(%__MODULE__{combatant: combatant}), do: combatant
  end

  defp combatant(unit_id, type, opts \\ []) do
    Combatant.new!(%{
      unit_id: unit_id,
      unit_type: type,
      base_stats: %{str: 1, agi: 1, vit: 1, int: 1, dex: 1, luk: 1},
      combat_stats: %{
        atk: 0,
        def: 0,
        hit: Keyword.get(opts, :hit, 200),
        flee: Keyword.get(opts, :flee, 0),
        perfect_dodge: 0,
        hit_rate_bonus_pct: Keyword.get(opts, :hit_rate_bonus_pct, 0)
      },
      progression: %{base_level: 1, job_level: 1},
      element: {:neutral, 1},
      race: :formless,
      size: :medium,
      weapon: %{type: :fist, element: :neutral, size: :medium},
      attack_range: Keyword.get(opts, :attack_range, 5),
      attack_delay_ms: Keyword.get(opts, :attack_delay_ms, 500),
      position: Keyword.get(opts, :position, {150, 150}),
      map_name: Keyword.get(opts, :map_name, "prontera")
    })
  end

  defp dual_dagger_player, do: dagger_player(40)

  defp dagger_player(left_base_atk \\ nil) do
    stats = %PlayerStats{
      base_stats: %BaseStats{str: 1, agi: 1, vit: 1, int: 1, dex: 200, luk: 1},
      derived_stats: %DerivedStats{max_hp: 100, max_sp: 100, aspd: 150},
      combat_stats: %CombatStats{
        atk: 180,
        def: 0,
        hit: 200,
        flee: 0,
        critical: 0,
        perfect_dodge: 0,
        passive_atk: 0
      },
      current_state: %CurrentState{hp: 100, sp: 100},
      progression: %PlayerProgression{base_level: 50, job_level: 30, learned_skills: %{}},
      equipment: %Equipment{},
      right_hand: weapon_hand(:right_hand, 100),
      left_hand: if(left_base_atk, do: weapon_hand(:left_hand, left_base_atk))
    }

    state = %PlayerState{
      character_id: 1001,
      x: 150,
      y: 150,
      map_name: "prontera",
      action_state: :idle,
      stats: stats
    }

    {stats, state}
  end

  defp weapon_hand(slot, base_atk) do
    %WeaponHand{
      weapon_level: 1,
      item_id: 1201,
      subtype: :dagger,
      element: :neutral,
      base_atk: base_atk,
      refine_atk: 0,
      overrefine_band: 0,
      slot: slot
    }
  end

  defp living_mob_state(combatant, x, y) do
    state =
      struct(MobState, %{
        instance_id: combatant.unit_id,
        hp: 1_000,
        is_dead: false,
        x: x,
        y: y,
        map_name: combatant.map_name
      })

    stub(MobState, :to_combatant, fn ^state -> combatant end)
    state
  end

  describe "execute_attack/4 committed action" do
    setup :setup_ets_tables

    test "dispatches after validation and rebuilds the attacker after owner recalculation" do
      target = combatant(2001, :mob)
      target_state = living_mob_state(target, 150, 150)
      attacker = combatant(1001, :player, hit_rate_bonus_pct: 0)
      recalculated = combatant(1001, :player, hit_rate_bonus_pct: 25)
      player = %FakeUnit{combatant: attacker}

      stub(UnitRegistry, :get_unit, fn :mob, 2001 -> {:ok, {FakeUnit, target_state, self()}} end)
      stub(SpatialIndex, :get_unit_position, fn :mob, 2001 -> {:ok, {150, 150, "prontera"}} end)

      expect(StatusInterpreter, :on_committed_action, fn :player, 1001, :normal_attack ->
        :changed
      end)

      expect(HitCalculations, :calculate_hit_result, fn attacker_stats, _defender_stats ->
        assert attacker_stats.hit_rate_bonus_pct == 25
        :miss
      end)

      recalculate = fn _validated_player -> %FakeUnit{combatant: recalculated} end

      assert {:ok, %FakeUnit{combatant: ^recalculated}} =
               Combat.execute_attack(attacker, player, 2001, recalculate)
    end

    test "does not dispatch for a rejected target" do
      attacker = combatant(1001, :player)
      player = %FakeUnit{combatant: attacker}

      stub(UnitRegistry, :get_unit, fn :mob, 9999 -> {:error, :not_found} end)
      reject(&StatusInterpreter.on_committed_action/3)

      assert {{:error, :target_not_found}, %FakeUnit{combatant: ^attacker}} =
               Combat.execute_attack(attacker, player, 9999, &Function.identity/1)
    end
  end

  describe "execute_attack/3 persistent hit-rate bonus" do
    setup :setup_ets_tables

    test "normal attacks publish the attacker's multiplicative hit-rate bonus" do
      target = combatant(2001, :mob)
      target_state = living_mob_state(target, 150, 150)
      without_bonus = combatant(1001, :player)
      with_bonus = combatant(1002, :player, hit_rate_bonus_pct: 20)

      stub(UnitRegistry, :get_unit, fn :mob, 2001 -> {:ok, {FakeUnit, target_state, self()}} end)
      stub(SpatialIndex, :get_unit_position, fn :mob, 2001 -> {:ok, {150, 150, "prontera"}} end)

      expect(HitCalculations, :calculate_hit_result, 2, fn attacker_stats, _defender_stats ->
        send(self(), {:hit_rate_bonus_pct, attacker_stats.hit_rate_bonus_pct})
        :miss
      end)

      assert :ok = Combat.execute_attack(without_bonus, %FakeUnit{combatant: without_bonus}, 2001)
      assert :ok = Combat.execute_attack(with_bonus, %FakeUnit{combatant: with_bonus}, 2001)
      assert_received {:hit_rate_bonus_pct, 0}
      assert_received {:hit_rate_bonus_pct, 20}
    end

    test "a missed boosted swing never applies its Poison rider" do
      target = combatant(2001, :mob)
      target_state = living_mob_state(target, 150, 150)
      attacker = combatant(1001, :player)

      stub(UnitRegistry, :get_unit, fn :mob, 2001 -> {:ok, {FakeUnit, target_state, self()}} end)
      stub(SpatialIndex, :get_unit_position, fn :mob, 2001 -> {:ok, {150, 150, "prontera"}} end)

      expect(StatusInterpreter, :before_normal_attack, fn :player, 1001, _attack_info ->
        %{damage_rate: 300, poison: %{chance: 100, level: 10, duration: 60_000}}
      end)

      expect(HitCalculations, :calculate_hit_result, fn _attacker_stats, _defender_stats ->
        :miss
      end)

      reject(&StatusInterpreter.apply_status/4)

      assert :ok = Combat.execute_attack(attacker, %FakeUnit{combatant: attacker}, 2001)
    end
  end

  describe "execute_attack/3 handed weapon swings" do
    test "absorbs dual components per hand and publishes their one HP mutation" do
      test_pid = self()
      {stats, player_state} = dual_dagger_player()
      target = combatant(2001, :mob)
      target_state = living_mob_state(target, 150, 150)

      stub(UnitRegistry, :get_unit, fn :mob, 2001 -> {:ok, {FakeUnit, target_state, self()}} end)
      stub(SpatialIndex, :get_unit_position, fn :mob, 2001 -> {:ok, {150, 150, "prontera"}} end)
      stub(Passives, :attack_replacement, fn _player -> :normal end)
      stub(Passives, :attack_procs, fn _player -> %{} end)
      stub(Passives, :right_hand_damage_rate, fn _player -> 100 end)
      stub(Passives, :left_hand_damage_rate, fn _player -> 100 end)

      stub(DamageCalculator, :calculate_damage, fn _attacker, _defender ->
        {:ok, %{damage: 100, is_critical: false}}
      end)

      stub(DamageCalculator, :calculate_damage, fn _attacker, _defender, _opts ->
        {:ok, %{damage: 100, is_critical: false}}
      end)

      stub(DamageCalculator, :calculate_secondary_hand_damage, fn _attacker, _defender, _opts ->
        {:ok, %{damage: 40, is_critical: false}}
      end)

      expect(StatusInterpreter, :before_normal_attack, fn :player, 1001, attack_info ->
        assert attack_info == %{target: {:mob, 2001}, element: :neutral}
        %{damage_rate: 150}
      end)

      expect(StatusInterpreter, :absorb_hit, fn :mob, 2001, 250, hit_info ->
        assert hit_info.components == [
                 {:primary, 250, :neutral},
                 {:secondary, 100, :neutral}
               ]

        {250, :hit}
      end)

      expect(StatusInterpreter, :absorb_hit, fn :mob, 2001, 100, _hit_info -> {100, :hit} end)

      expect(StatusInterpreter, :after_damage_taken, fn :mob, 2001, hit_info ->
        assert hit_info.damage == 350
        assert hit_info.attacker == {:player, 1001}
        0
      end)

      expect(MobSession, :apply_damage, fn _pid, 350, {:player, 1001}, _metadata -> :ok end)
      expect(Passives, :after_normal_hit, fn ^player_state, _hit -> :ok end)

      expect(
        EquipBreak,
        :resolve,
        fn %{wearer: %Combatant{unit_id: 1001}}, {:mob, ^target_state} -> [] end
      )

      expect(StatusInterpreter, :on_dealt_damage, fn :player, 1001, _hit -> [] end)
      expect(OnHitEffects, :after_hit, fn _attacker, ^target, %{damage: 350}, _opts -> :ok end)
      expect(HpDrain, :roll, fn _attacker, 250 -> 0 end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
        send(test_pid, {:packet, packet})
        :ok
      end)

      capture_log(fn ->
        assert :ok = Combat.execute_attack(stats, player_state, 2001)
      end)

      assert_received {:packet, %DamageDealt{damage: 250, damage2: 100, div: 1}}
      refute_received {:packet, %DamageDealt{}}
    end
  end

  describe "execute_attack/3 equipment coma" do
    test "splash targets make and deliver their own coma decisions" do
      test_pid = self()

      splash_owner =
        spawn(fn ->
          receive do
            :stop -> :ok
          end
        end)

      on_exit(fn -> send(splash_owner, :stop) end)
      {stats, player_state} = dagger_player()

      stats = put_in(stats.modifiers.equipment, %{splash_range: 3})
      player_state = %{player_state | stats: stats}
      primary = combatant(2001, :mob)
      primary_state = living_mob_state(primary, 150, 150)
      splash_state = %{player_state | character_id: 3001}

      stub(MapFlags, :get, fn
        "prontera", :pvp -> true
        _map_name, _flag -> false
      end)

      stub(UnitRegistry, :get_unit, fn
        :mob, 2001 -> {:ok, {FakeUnit, primary_state, test_pid}}
        :player, 3001 -> {:ok, {PlayerState, splash_state, splash_owner}}
      end)

      stub(UnitRegistry, :get_player_pid, fn
        3001 -> {:ok, splash_owner}
        _ -> {:error, :not_found}
      end)

      stub(SpatialIndex, :get_unit_position, fn :mob, 2001 -> {:ok, {150, 150, "prontera"}} end)

      stub(SpatialIndex, :get_all_units_in_range, fn _map, _x, _y, _radius ->
        [{:player, 3001}]
      end)

      stub(Passives, :attack_replacement, fn _player -> :normal end)
      stub(Passives, :attack_procs, fn _player -> %{} end)

      stub(DamageCalculator, :calculate_damage, fn _attacker, _defender, _opts ->
        {:ok, %{damage: 50, is_critical: false}}
      end)

      stub(DamageCalculator, :calculate_damage, fn _attacker, _defender ->
        {:ok, %{damage: 50, is_critical: false}}
      end)

      expect(EquipComa, :trigger?, 2, fn _attacker, target ->
        send(test_pid, {:coma_decision, target.unit_id})
        target.unit_id == 3001
      end)

      expect(StatusInterpreter, :absorb_hit, fn :mob, 2001, 50, hit_info ->
        refute hit_info.coma?
        {50, :hit}
      end)

      expect(StatusInterpreter, :absorb_hit, fn :player, 3001, 50, hit_info ->
        assert hit_info.coma?
        {50, :hit}
      end)

      expect(MobSession, :apply_damage, fn ^test_pid, 50, {:player, 1001}, _metadata -> :ok end)
      expect(PlayerSession, :apply_coma, fn ^splash_owner, {:player, 1001}, _metadata -> :ok end)
      reject(&PlayerSession.apply_damage/4)
      reject(&MobSession.apply_coma/2)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

      capture_log(fn ->
        assert :ok = Combat.execute_attack(stats, player_state, 2001)
      end)

      assert_received {:coma_decision, 2001}
      assert_received {:coma_decision, 3001}
    end

    test "one guaranteed coma decision covers both hands without later ordinary damage" do
      {stats, player_state} = dual_dagger_player()
      target = combatant(2001, :mob)
      target_state = living_mob_state(target, 150, 150)

      stub(UnitRegistry, :get_unit, fn :mob, 2001 -> {:ok, {FakeUnit, target_state, self()}} end)
      stub(SpatialIndex, :get_unit_position, fn :mob, 2001 -> {:ok, {150, 150, "prontera"}} end)
      stub(Passives, :attack_replacement, fn _player -> :normal end)
      stub(Passives, :attack_procs, fn _player -> %{} end)
      stub(Passives, :right_hand_damage_rate, fn _player -> 100 end)
      stub(Passives, :left_hand_damage_rate, fn _player -> 100 end)

      stub(DamageCalculator, :calculate_damage, fn _attacker, _defender, _opts ->
        {:ok, %{damage: 100, is_critical: false}}
      end)

      stub(DamageCalculator, :calculate_secondary_hand_damage, fn _attacker, _defender, _opts ->
        {:ok, %{damage: 40, is_critical: false}}
      end)

      expect(EquipComa, :trigger?, fn attacker, defender ->
        assert attacker.unit_id == 1001
        assert defender.unit_id == 2001
        true
      end)

      expect(StatusInterpreter, :absorb_hit, fn :mob, 2001, 100, hit_info ->
        assert hit_info.coma?

        assert hit_info.components == [
                 {:primary, 100, :neutral},
                 {:secondary, 40, :neutral}
               ]

        {100, :hit}
      end)

      expect(StatusInterpreter, :absorb_hit, fn :mob, 2001, 40, _hit_info -> {40, :hit} end)

      reject(&MobSession.apply_damage/4)
      expect(MobSession, :apply_coma, fn _pid, {:player, 1001}, _metadata -> :ok end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

      capture_log(fn ->
        assert :ok = Combat.execute_attack(stats, player_state, 2001)
      end)
    end

    test "a failed coma decision preserves ordinary damage" do
      {stats, player_state} = dagger_player()
      target = combatant(2001, :mob)
      target_state = living_mob_state(target, 150, 150)

      stub(UnitRegistry, :get_unit, fn :mob, 2001 -> {:ok, {FakeUnit, target_state, self()}} end)
      stub(SpatialIndex, :get_unit_position, fn :mob, 2001 -> {:ok, {150, 150, "prontera"}} end)
      stub(Passives, :attack_replacement, fn _player -> :normal end)
      stub(Passives, :attack_procs, fn _player -> %{} end)

      stub(DamageCalculator, :calculate_damage, fn _attacker, _defender, _opts ->
        {:ok, %{damage: 50, is_critical: false}}
      end)

      expect(EquipComa, :trigger?, fn _attacker, _target -> false end)

      expect(StatusInterpreter, :absorb_hit, fn :mob, 2001, 50, hit_info ->
        refute hit_info.coma?
        {50, :hit}
      end)

      reject(&MobSession.apply_coma/2)
      expect(MobSession, :apply_damage, fn _pid, 50, {:player, 1001}, _metadata -> :ok end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

      capture_log(fn ->
        assert :ok = Combat.execute_attack(stats, player_state, 2001)
      end)
    end

    test "race vanish replacement is resolved before the coma decision" do
      attacker =
        1001
        |> combatant(:player)
        |> Map.put(:equip_modifiers, %{
          {:hp_vanish_race_rate, :formless} => 1_000,
          {:hp_vanish_race_percent, :formless} => 50
        })

      player_state = %FakeUnit{combatant: attacker, x: 150, y: 150}
      target = %{combatant(2001, :mob) | max_hp: 1_000}
      target_state = living_mob_state(target, 150, 150)

      stub(UnitRegistry, :get_unit, fn :mob, 2001 -> {:ok, {FakeUnit, target_state, self()}} end)
      stub(SpatialIndex, :get_unit_position, fn :mob, 2001 -> {:ok, {150, 150, "prontera"}} end)
      stub(Passives, :attack_replacement, fn _player -> :normal end)

      stub(DamageCalculator, :calculate_damage, fn _attacker, _defender, _opts ->
        {:ok, %{damage: 50, is_critical: false}}
      end)

      expect(EquipComa, :trigger?, fn _attacker, _target -> true end)

      expect(StatusInterpreter, :absorb_hit, fn :mob, 2001, 50, hit_info ->
        assert hit_info.coma?
        {50, :hit}
      end)

      reject(&MobSession.apply_damage/4)
      expect(MobSession, :apply_coma, fn _pid, {:player, 1001}, _metadata -> :ok end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

      capture_log(fn ->
        assert :ok = Combat.execute_attack(attacker, player_state, 2001)
      end)
    end

    test "an SP-only Vellum replacement against a monster takes no SP and deals no coma or HP damage" do
      attacker =
        1001
        |> combatant(:player)
        |> Map.put(:equip_modifiers, %{
          {:sp_vanish_race_rate, :formless} => 1_000,
          {:sp_vanish_race_percent, :formless} => 50
        })

      player_state = %FakeUnit{combatant: attacker, x: 150, y: 150}
      target = %{combatant(2001, :mob) | max_sp: 200}
      target_state = %{living_mob_state(target, 150, 150) | sp: 100}
      stub(MobState, :to_combatant, fn ^target_state -> target end)

      stub(UnitRegistry, :get_player_pid, fn _ -> {:error, :not_found} end)
      stub(UnitRegistry, :get_unit, fn :mob, 2001 -> {:ok, {FakeUnit, target_state, self()}} end)
      stub(SpatialIndex, :get_unit_position, fn :mob, 2001 -> {:ok, {150, 150, "prontera"}} end)
      stub(Passives, :attack_replacement, fn _player -> :normal end)

      stub(DamageCalculator, :calculate_damage, fn _attacker, _defender, _opts ->
        {:ok, %{damage: 50, is_critical: false}}
      end)

      reject(&EquipComa.trigger?/2)
      expect(StatusInterpreter, :absorb_hit, fn :mob, 2001, 50, _hit_info -> {50, :hit} end)
      reject(&MobSession.apply_coma/2)
      reject(&MobSession.apply_damage/4)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

      capture_log(fn ->
        assert :ok = Combat.execute_attack(attacker, player_state, 2001)
      end)

      refute_received {:"$gen_cast", {:unit, _sp_message}}
    end

    test "a landed player swing carries coma to a player owner" do
      {stats, player_state} = dagger_player()
      target_state = %{player_state | character_id: 3001}
      target_pid = self()

      stub(MapFlags, :get, fn
        "prontera", :pvp -> true
        _map_name, _flag -> false
      end)

      stub(UnitRegistry, :get_player_pid, fn 3001 -> {:ok, target_pid} end)

      stub(UnitRegistry, :get_unit, fn :player, 3001 ->
        {:ok, {PlayerState, target_state, target_pid}}
      end)

      stub(Passives, :attack_replacement, fn _player -> :normal end)
      stub(Passives, :attack_procs, fn _player -> %{} end)

      stub(DamageCalculator, :calculate_damage, fn _attacker, _defender, _opts ->
        {:ok, %{damage: 50, is_critical: false}}
      end)

      expect(EquipComa, :trigger?, fn attacker, target ->
        assert attacker.unit_type == :player
        assert target.unit_type == :player
        true
      end)

      expect(StatusInterpreter, :absorb_hit, fn :player, 3001, 50, hit_info ->
        assert hit_info.coma?
        {50, :hit}
      end)

      reject(&PlayerSession.apply_damage/4)
      expect(PlayerSession, :apply_coma, fn ^target_pid, {:player, 1001}, _metadata -> :ok end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

      capture_log(fn ->
        assert :ok = Combat.execute_attack(stats, player_state, 3001)
      end)
    end

    for outcome <- [:miss, :perfect_dodge] do
      test "#{outcome} rolls equipment coma and delivers nothing on a failed roll" do
        attacker = combatant(1001, :player)
        player_state = %FakeUnit{combatant: attacker, x: 150, y: 150}
        target = combatant(2001, :mob)
        target_state = living_mob_state(target, 150, 150)

        stub(UnitRegistry, :get_unit, fn :mob, 2001 ->
          {:ok, {FakeUnit, target_state, self()}}
        end)

        stub(SpatialIndex, :get_unit_position, fn :mob, 2001 ->
          {:ok, {150, 150, "prontera"}}
        end)

        stub(Passives, :attack_replacement, fn _player -> :normal end)

        expect(HitCalculations, :calculate_hit_result, fn _attacker, _target ->
          unquote(outcome)
        end)

        expect(EquipComa, :trigger?, fn _attacker, _target -> false end)
        reject(&DamageCalculator.calculate_damage/3)
        reject(&MobSession.apply_coma/2)
        reject(&MobSession.apply_damage/4)
        stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

        capture_log(fn ->
          assert :ok = Combat.execute_attack(attacker, player_state, 2001)
        end)
      end
    end

    test "full absorption consumes one connected roll but delivers no coma mutation" do
      {stats, player_state} = dagger_player()
      target = combatant(2001, :mob)
      target_state = living_mob_state(target, 150, 150)

      stub(UnitRegistry, :get_unit, fn :mob, 2001 -> {:ok, {FakeUnit, target_state, self()}} end)
      stub(SpatialIndex, :get_unit_position, fn :mob, 2001 -> {:ok, {150, 150, "prontera"}} end)
      stub(Passives, :attack_replacement, fn _player -> :normal end)
      stub(Passives, :attack_procs, fn _player -> %{} end)

      stub(DamageCalculator, :calculate_damage, fn _attacker, _defender, _opts ->
        {:ok, %{damage: 50, is_critical: false}}
      end)

      expect(EquipComa, :trigger?, fn _attacker, _target -> true end)

      expect(StatusInterpreter, :absorb_hit, fn :mob, 2001, 50, hit_info ->
        assert hit_info.coma?
        {0, :hit}
      end)

      reject(&MobSession.apply_coma/2)
      reject(&MobSession.apply_damage/4)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

      capture_log(fn ->
        assert :ok = Combat.execute_attack(stats, player_state, 2001)
      end)
    end

    test "zero calculated damage rolls coma and keeps the zero packet" do
      test_pid = self()
      {stats, player_state} = dagger_player()
      target = combatant(2001, :mob)
      target_state = living_mob_state(target, 150, 150)

      stub(UnitRegistry, :get_player_pid, fn _ -> {:error, :not_found} end)

      stub(UnitRegistry, :get_unit, fn :mob, 2001 -> {:ok, {FakeUnit, target_state, test_pid}} end)

      stub(SpatialIndex, :get_unit_position, fn :mob, 2001 -> {:ok, {150, 150, "prontera"}} end)
      stub(Passives, :attack_replacement, fn _player -> :normal end)
      stub(Passives, :attack_procs, fn _player -> %{} end)

      stub(DamageCalculator, :calculate_damage, fn _attacker, _defender, _opts ->
        {:ok, %{damage: 0, is_critical: false}}
      end)

      expect(EquipComa, :trigger?, fn _attacker, _target -> false end)
      reject(&StatusInterpreter.absorb_hit/4)
      reject(&MobSession.apply_coma/2)
      reject(&MobSession.apply_damage/4)

      expect(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
        send(test_pid, {:packet, packet})
        :ok
      end)

      capture_log(fn ->
        assert :ok = Combat.execute_attack(stats, player_state, 2001)
      end)

      assert_received {:packet,
                       %DamageDealt{src_id: 1001, target_id: 2001, damage: 0, damage2: 0}}
    end

    test "a Homunculus normal attacker never consults player equipment coma" do
      {_stats, target_state} = dagger_player()
      target_state = %{target_state | character_id: 3001}
      target_pid = self()

      attacker_state =
        build(:homunculus_state,
          id: 1,
          owner_character_id: 1001,
          owner_session_pid: self(),
          class_id: 6001,
          name: "Attacker",
          lifecycle: :active,
          hp: 100,
          max_hp: 100,
          sp: 50,
          max_sp: 50,
          world_gid: 4001,
          map_name: "prontera",
          x: 150,
          y: 150,
          combat_stats: %{HomunculusState.__struct__().combat_stats | hit: 200}
        )

      stub(MapFlags, :get, fn
        "prontera", :pvp -> true
        _map_name, _flag -> false
      end)

      stub(UnitRegistry, :get_player_pid, fn 3001 -> {:ok, target_pid} end)

      stub(UnitRegistry, :get_unit, fn
        :player, 3001 -> {:ok, {PlayerState, target_state, target_pid}}
        :player, 1001 -> {:error, :not_found}
      end)

      stub(DamageCalculator, :calculate_damage, fn _attacker, _defender ->
        {:ok, %{damage: 10, is_critical: false}}
      end)

      reject(&EquipComa.trigger?/2)
      reject(&PlayerSession.apply_coma/2)

      expect(PlayerSession, :apply_damage, fn ^target_pid, 10, {:homunculus, 4001}, _metadata ->
        :ok
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

      assert :ok = AutoAttack.execute_homunculus_attack(attacker_state, {:player, 3001})
    end

    test "a landed player swing carries coma to a Homunculus owner" do
      attacker = combatant(1001, :player)
      player_state = %FakeUnit{combatant: attacker, x: 150, y: 150}
      target_pid = start_relay()

      target_state =
        build(:homunculus_state,
          id: 1,
          owner_character_id: 3001,
          owner_session_pid: target_pid,
          class_id: 6001,
          name: "Target",
          lifecycle: :active,
          hp: 100,
          max_hp: 100,
          sp: 50,
          max_sp: 50,
          world_gid: 4001,
          map_name: "prontera",
          x: 150,
          y: 150,
          combat_stats: %{HomunculusState.__struct__().combat_stats | flee: 0}
        )

      stub(MapFlags, :get, fn
        "prontera", :pvp -> true
        _map_name, _flag -> false
      end)

      stub(UnitRegistry, :get_unit, fn
        :homunculus, 4001 -> {:ok, {HomunculusState, target_state, target_pid}}
        :player, 3001 -> {:error, :not_found}
      end)

      stub(SpatialIndex, :get_unit_position, fn :homunculus, 4001 ->
        {:ok, {150, 150, "prontera"}}
      end)

      stub(DamageCalculator, :calculate_damage, fn _attacker, _defender, _opts ->
        {:ok, %{damage: 50, is_critical: false}}
      end)

      expect(EquipComa, :trigger?, fn ^attacker, target ->
        assert target.unit_type == :homunculus
        true
      end)

      expect(StatusInterpreter, :absorb_hit, fn :homunculus, 4001, 50, hit_info ->
        assert hit_info.coma?
        {50, :hit}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

      capture_log(fn ->
        assert :ok = Combat.execute_attack(attacker, player_state, {:homunculus, 4001})
      end)

      assert_receive {:relayed,
                      {:"$gen_cast",
                       {:homunculus, {:apply_coma, 4001, {:player, 1001}, %{damage_broken: _}}}}}
    end
  end

  describe "execute_attack/3 multi-hit procs" do
    setup do
      {stats, player_state} = dagger_player()
      target = combatant(2001, :mob)
      target_state = living_mob_state(target, 150, 150)

      stub(UnitRegistry, :get_unit, fn :mob, 2001 -> {:ok, {FakeUnit, target_state, self()}} end)
      stub(SpatialIndex, :get_unit_position, fn :mob, 2001 -> {:ok, {150, 150, "prontera"}} end)

      stub(DamageCalculator, :calculate_damage, fn _a, _d, _opts ->
        {:ok, %{damage: 50, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

      %{player_state: player_state, stats: stats, target: target, target_state: target_state}
    end

    test "an intercepting target status ends the swing with no damage before Trifecta" do
      attacker =
        1001
        |> combatant(:player, attack_range: 1)
        |> put_in([Access.key!(:weapon), :element], :poison)

      player_state = %FakeUnit{combatant: attacker, x: 150, y: 150}

      stub(StatusInterpreter, :before_weapon_hit, fn :mob, 2001, attack_info ->
        send(self(), {:intercept_probe, attack_info})
        {:intercept, :caught}
      end)

      reject(&Passives.attack_replacement/1)
      reject(&DamageCalculator.calculate_damage/2)
      reject(&EquipComa.trigger?/2)

      assert :intercepted = Combat.execute_attack(attacker, player_state, 2001)

      assert_received {:intercept_probe,
                       %{
                         attacker: {:player, 1001},
                         target: {:mob, 2001},
                         attacker_boss?: false,
                         attacker_root_level: 0,
                         basic_attack?: true,
                         element: :poison,
                         distance: 0
                       }}
    end

    test "a shield block is a damage-stage stop of the calculated swing, not a swing interception",
         %{player_state: player_state, stats: stats} do
      test_pid = self()

      expect(StatusInterpreter, :absorb_hit, fn :mob, 2001, 50, %{dmg_type: :physical} ->
        {0, :hit}
      end)

      expect(EquipComa, :trigger?, fn _attacker, _target -> false end)
      reject(&MobSession.apply_coma/2)
      expect(MobSession, :apply_damage, fn _pid, 0, _attacker_id, _metadata -> :ok end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
        send(test_pid, {:packet, packet})
        :ok
      end)

      assert :ok = Combat.execute_attack(stats, player_state, 2001)

      assert_received {:packet, %DamageDealt{src_id: 1001, target_id: 2001, damage: 0}}
    end

    test "applies one aggregate mutation for a two-division Double Attack",
         %{player_state: player_state, stats: stats} do
      test_pid = self()

      stub(Passives, :attack_procs, fn _player -> %{multi_hit: 2} end)

      expect(MobSession, :apply_damage, fn _pid, damage, _attacker_id, _metadata ->
        send(test_pid, {:damage_applied, damage})
        :ok
      end)

      capture_log(fn ->
        assert Combat.execute_attack(stats, player_state, 2001) == :ok
      end)

      assert_received {:damage_applied, 100}
      refute_received {:damage_applied, _}
    end

    test "the broadcast packet carries div 2 and the multi-hit type when multi_hit: 2",
         %{player_state: player_state, stats: stats} do
      test_pid = self()

      stub(Passives, :attack_procs, fn _player -> %{multi_hit: 2} end)
      stub(MobSession, :apply_damage, fn _pid, _damage, _attacker_id, _metadata -> :ok end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
        send(test_pid, {:packet, packet})
        :ok
      end)

      capture_log(fn ->
        assert Combat.execute_attack(stats, player_state, 2001) == :ok
      end)

      assert_received {:packet, %DamageDealt{} = packet}
      assert packet.div == 2
      assert packet.damage == 100
      assert packet.damage2 == 0
      assert packet.type == 8
    end

    test "a consuming pre-delivery modifier sees Double Attack once",
         %{player_state: player_state, stats: stats} do
      test_pid = self()

      stub(Passives, :attack_procs, fn _player -> %{multi_hit: 2} end)
      expect(StatusInterpreter, :absorb_hit, fn :mob, 2001, 100, _hit_info -> {100, :hit} end)

      stub(MobSession, :apply_damage, fn _pid, damage, _attacker_id, _metadata ->
        send(test_pid, {:damage_applied, damage})
        :ok
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
        send(test_pid, {:packet, packet})
        :ok
      end)

      capture_log(fn ->
        assert Combat.execute_attack(stats, player_state, 2001) == :ok
      end)

      assert_received {:damage_applied, 100}
      refute_received {:damage_applied, _}
      assert_received {:packet, %DamageDealt{damage: 100, damage2: 0, div: 2}}
      refute_received {:packet, %DamageDealt{}}
    end

    test "a fully absorbed Double Attack shows one division and keeps its multi-hit type",
         %{player_state: player_state, stats: stats} do
      test_pid = self()

      stub(Passives, :attack_procs, fn _player -> %{multi_hit: 2} end)
      expect(StatusInterpreter, :absorb_hit, fn :mob, 2001, 100, _hit_info -> {0, :hit} end)
      stub(MobSession, :apply_damage, fn _pid, _damage, _attacker_id, _metadata -> :ok end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
        send(test_pid, {:packet, packet})
        :ok
      end)

      capture_log(fn ->
        assert Combat.execute_attack(stats, player_state, 2001) == :ok
      end)

      assert_received {:packet, %DamageDealt{damage: 0, damage2: 0, div: 1, type: 8}}
      refute_received {:packet, %DamageDealt{div: 2}}
    end

    test "applies damage once and packet reflects a single hit when no proc",
         %{player_state: player_state, stats: stats} do
      test_pid = self()

      stub(Passives, :attack_procs, fn _player -> %{} end)

      expect(MobSession, :apply_damage, 1, fn _pid, damage, _attacker_id, _metadata ->
        send(test_pid, {:damage_applied, damage})
        :ok
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
        send(test_pid, {:packet, packet})
        :ok
      end)

      capture_log(fn ->
        assert Combat.execute_attack(stats, player_state, 2001) == :ok
      end)

      assert_received {:damage_applied, 50}
      refute_received {:damage_applied, _}

      assert_received {:packet, %DamageDealt{} = packet}
      assert packet.div == 1
      assert packet.damage == 50
    end

    test "rolls the proc's :chance and delivers the multi-hit when it succeeds",
         %{player_state: player_state, stats: stats} do
      test_pid = self()

      # Seed {1,2,3} yields :rand.uniform(100) == 27, at or below a 50% chance.
      :rand.seed(:exsss, {1, 2, 3})
      stub(Passives, :attack_procs, fn _player -> %{multi_hit: 2, chance: 50} end)

      expect(MobSession, :apply_damage, fn _pid, damage, _attacker_id, _metadata ->
        send(test_pid, {:damage_applied, damage})
        :ok
      end)

      capture_log(fn ->
        assert Combat.execute_attack(stats, player_state, 2001) == :ok
      end)

      assert_received {:damage_applied, 100}
      refute_received {:damage_applied, _}
    end

    test "rolls the proc's :chance and delivers a single hit when it fails",
         %{player_state: player_state, stats: stats} do
      test_pid = self()

      # Seed {6,7,8} yields :rand.uniform(100) == 87, above a 50% chance.
      :rand.seed(:exsss, {6, 7, 8})
      stub(Passives, :attack_procs, fn _player -> %{multi_hit: 2, chance: 50} end)

      expect(MobSession, :apply_damage, 1, fn _pid, damage, _attacker_id, _metadata ->
        send(test_pid, {:damage_applied, damage})
        :ok
      end)

      capture_log(fn ->
        assert Combat.execute_attack(stats, player_state, 2001) == :ok
      end)

      assert_received {:damage_applied, 50}
      refute_received {:damage_applied, _}
    end

    test "a replacement emits only the skill hit and returns its combo window",
         %{player_state: player_state, stats: stats} do
      test_pid = self()

      stub(Passives, :attack_replacement, fn _player ->
        {:skill_attack,
         [
           skill_id: 263,
           skill_level: 5,
           skill_ratio: 200,
           hit_divisions: -3,
           skip_crit: true
         ], :quadruple}
      end)

      reject(&DamageCalculator.calculate_damage/2)

      expect(DamageCalculator, :calculate_damage, fn _attacker, _target, opts ->
        assert opts[:skill_ratio] == 200
        {:ok, %{damage: 75, is_critical: false}}
      end)

      expect(MobSession, :apply_damage, fn _pid, 75, _attacker_id, _metadata -> :ok end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
        send(test_pid, {:packet, packet})
        :ok
      end)

      assert {:ok, {:combo, :quadruple, 596}} =
               Combat.execute_attack(stats, player_state, 2001)

      assert_received {:packet, %SkillDamage{skill_id: 263, div: 3, damage: 75}}
      refute_received {:packet, %DamageDealt{}}
    end

    test "a replacement can miss flee without falling back to normal damage",
         %{
           player_state: player_state,
           stats: stats,
           target: target,
           target_state: target_state
         } do
      high_flee_target = %{
        target
        | combat_stats: %{target.combat_stats | flee: 10_000}
      }

      stub(MobState, :to_combatant, fn ^target_state -> high_flee_target end)
      stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :miss end)

      stub(Passives, :attack_replacement, fn _player ->
        {:skill_attack,
         [
           skill_id: 263,
           skill_level: 5,
           skill_ratio: 200,
           hit_divisions: -3,
           skip_crit: true
         ], :quadruple}
      end)

      reject(&DamageCalculator.calculate_damage/2)
      reject(&DamageCalculator.calculate_damage/3)
      reject(&MobSession.apply_damage/4)

      test_pid = self()

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
        send(test_pid, {:packet, packet})
        :ok
      end)

      assert {:ok, {:combo, :quadruple, 596}} =
               Combat.execute_attack(stats, player_state, 2001)

      assert_received {:packet, %SkillDamage{skill_id: 263, div: 1, damage: 0}}
      refute_received {:packet, %DamageDealt{}}
    end
  end

  describe "execute_attack/3 weapon element" do
    setup do
      # Attacker with a resolved non-neutral weapon element (e.g. a Fire Arrow
      # equipped on a bow), so handle_player_attack_hit builds hit_info with
      # attacker_combatant.weapon.element rather than a hardcoded :neutral.
      attacker = combatant(1001, :player)
      attacker = %{attacker | weapon: %{attacker.weapon | element: :fire}}
      target = combatant(2001, :mob)

      player_state = %FakeUnit{combatant: attacker, x: 150, y: 150}
      target_state = living_mob_state(target, 150, 150)

      stub(UnitRegistry, :get_unit, fn :mob, 2001 -> {:ok, {FakeUnit, target_state, self()}} end)
      stub(SpatialIndex, :get_unit_position, fn :mob, 2001 -> {:ok, {150, 150, "prontera"}} end)

      stub(DamageCalculator, :calculate_damage, fn _a, _d, _opts ->
        {:ok, %{damage: 50, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      stub(Passives, :attack_procs, fn _player -> %{} end)

      %{player_state: player_state, stats: attacker}
    end

    # NOTE: the DamageDealt basic-attack packet carries no element field, and since
    # this mob target has no active statuses, the pre-damage absorb hook is a no-op,
    # so the element is not observable on the broadcast packet. This test exercises
    # the hit_info construction that reads attacker_combatant.weapon.element, guarding
    # the field access; functional element correctness is covered in damage_calculator_test.
    test "a non-neutral weapon element drives a successful basic attack",
         %{player_state: player_state, stats: stats} do
      test_pid = self()

      expect(MobSession, :apply_damage, 1, fn _pid, damage, _attacker_id, _metadata ->
        send(test_pid, {:damage_applied, damage})
        :ok
      end)

      capture_log(fn ->
        assert Combat.execute_attack(stats, player_state, 2001) == :ok
      end)

      assert_received {:damage_applied, 50}
    end
  end

  describe "execute_homunculus_attack/2 target validation" do
    setup :setup_ets_tables

    test "refuses a player playing dead without calculating the swing" do
      {_stats, target_state} = dagger_player()
      target_state = %{target_state | character_id: 3001}

      attacker_state =
        build(:homunculus_state,
          owner_character_id: 1001,
          lifecycle: :active,
          world_gid: 4001,
          map_name: "prontera",
          x: 150,
          y: 150
        )

      stub(MapFlags, :get, fn
        "prontera", :pvp -> true
        _map_name, _flag -> false
      end)

      stub(UnitRegistry, :get_player_pid, fn 3001 -> {:ok, self()} end)

      stub(UnitRegistry, :get_unit, fn :player, 3001 ->
        {:ok, {PlayerState, target_state, self()}}
      end)

      :ok = StatusStorage.apply_status(:player, 3001, :sc_trickdead, [])
      reject(&DamageCalculator.calculate_damage/2)
      reject(&PlayerSession.apply_damage/4)

      assert {:error, :invalid_target} =
               AutoAttack.execute_homunculus_attack(attacker_state, {:player, 3001})
    end
  end

  describe "execute_attack/3 target validation" do
    setup do
      attacker = combatant(1001, :player)
      player_state = %FakeUnit{combatant: attacker, x: 150, y: 150}
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      %{player_state: player_state, stats: attacker}
    end

    test "rejects an attack on a dead mob without applying damage",
         %{player_state: player_state, stats: stats} do
      dead_target =
        struct(MobState, %{is_dead: true, hp: 0, x: 150, y: 150, map_name: "prontera"})

      stub(UnitRegistry, :get_unit, fn :mob, 2001 -> {:ok, {FakeUnit, dead_target, self()}} end)
      stub(SpatialIndex, :get_unit_position, fn :mob, 2001 -> {:ok, {150, 150, "prontera"}} end)
      reject(&MobSession.apply_damage/4)

      assert {:error, :target_dead} = Combat.execute_attack(stats, player_state, 2001)
    end

    test "rejects an attack on a target on a different map without applying damage",
         %{player_state: player_state, stats: stats} do
      target = combatant(2001, :mob, map_name: "geffen")
      target_state = living_mob_state(target, 150, 150)
      stub(UnitRegistry, :get_unit, fn :mob, 2001 -> {:ok, {FakeUnit, target_state, self()}} end)
      stub(SpatialIndex, :get_unit_position, fn :mob, 2001 -> {:ok, {150, 150, "geffen"}} end)
      reject(&MobSession.apply_damage/4)

      assert {:error, :different_map} = Combat.execute_attack(stats, player_state, 2001)
    end
  end

  describe "execute_attack/3 equipment breaks" do
    setup do
      {stats, player_state} = dagger_player()
      target = combatant(2001, :mob)
      target_state = living_mob_state(target, 150, 150)

      stub(UnitRegistry, :get_unit, fn :mob, 2001 -> {:ok, {FakeUnit, target_state, self()}} end)
      stub(SpatialIndex, :get_unit_position, fn :mob, 2001 -> {:ok, {150, 150, "prontera"}} end)

      stub(UnitRegistry, :get_player_pid, fn
        1001 -> {:ok, self()}
        _id -> {:error, :not_found}
      end)

      stub(DamageCalculator, :calculate_damage, fn _a, _d, _opts ->
        {:ok, %{damage: 50, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      stub(Passives, :attack_procs, fn _player -> %{} end)
      stub(MobSession, :apply_damage, fn _pid, _damage, _attacker_id, _metadata -> :ok end)
      stub(MobSession, :note_hit_type, fn _pid, _attacker, _bf, _skill_id -> :ok end)

      %{player_state: player_state, stats: stats, target_state: target_state}
    end

    test "a {:self, :weapon} decision casts {:break_equip, :weapon} to the attacker session",
         %{player_state: player_state, stats: stats} do
      stub(EquipBreak, :resolve, fn _attacker, _target -> [{:self, :weapon}] end)

      capture_log(fn ->
        assert Combat.execute_attack(stats, player_state, 2001) == :ok
      end)

      assert_received {:"$gen_cast", {:inventory, {:break_equip, :weapon}}}
      refute_received {:"$gen_cast", {:inventory, {:break_equip, _}}}
    end

    test "the break roll fires once per attack even on a multi-hit swing",
         %{player_state: player_state, stats: stats} do
      test_pid = self()

      stub(Passives, :attack_procs, fn _player -> %{multi_hit: 2} end)
      stub(EquipBreak, :resolve, fn _attacker, _target -> [{:self, :weapon}] end)

      expect(MobSession, :apply_damage, fn _pid, damage, _attacker_id, _metadata ->
        send(test_pid, {:damage_applied, damage})
        :ok
      end)

      capture_log(fn ->
        assert Combat.execute_attack(stats, player_state, 2001) == :ok
      end)

      assert_received {:damage_applied, 100}
      refute_received {:damage_applied, _}
      assert_received {:"$gen_cast", {:inventory, {:break_equip, :weapon}}}
      refute_received {:"$gen_cast", {:inventory, {:break_equip, _}}}
    end

    test "resolve gets a {:mob, target_state} tuple and no decisions means no cast",
         %{player_state: player_state, stats: stats, target_state: target_state} do
      test_pid = self()

      stub(EquipBreak, :resolve, fn _attacker, target ->
        send(test_pid, {:resolve_target, target})
        []
      end)

      capture_log(fn ->
        assert Combat.execute_attack(stats, player_state, 2001) == :ok
      end)

      assert_received {:resolve_target, {:mob, ^target_state}}
      refute_received {:"$gen_cast", {:inventory, {:break_equip, _}}}
    end

    for {decision_slot, equip_location} <- [
          armor: :armor,
          shield: :left_hand,
          helm: :head_top
        ] do
      test "a target #{decision_slot} decision breaks #{equip_location} on the target session",
           %{player_state: player_state, stats: stats, target_state: target_state} do
        target_pid = start_relay()
        decision_slot = unquote(decision_slot)
        equip_location = unquote(equip_location)

        stub(UnitRegistry, :get_unit, fn :mob, 2001 ->
          {:ok, {FakeUnit, target_state, target_pid}}
        end)

        stub(EquipBreak, :resolve, fn _attacker, _target -> [{:target, decision_slot}] end)

        capture_log(fn ->
          assert Combat.execute_attack(stats, player_state, 2001) == :ok
        end)

        assert_receive {:relayed, {:"$gen_cast", {:inventory, {:break_equip, ^equip_location}}}}

        refute_received {:"$gen_cast", {:inventory, {:break_equip, _}}}
      end
    end

    # A player target is validated through the same versus funnel as every other
    # combat path; on a non-versus map two players are never enemies, so the
    # attack fails before damage is dealt or a break is rolled.
    test "a player target is rejected on a non-versus map",
         %{player_state: player_state, stats: stats} do
      test_pid = self()
      target_state = %{player_state | character_id: 3001}

      stub(MapFlags, :get, fn _map_name, _flag -> false end)

      stub(UnitRegistry, :get_unit, fn
        :mob, 3001 -> {:error, :not_found}
        :player, 3001 -> {:ok, {PlayerState, target_state, test_pid}}
      end)

      stub(UnitRegistry, :get_player_pid, fn 3001 -> {:ok, self()} end)

      stub(EquipBreak, :resolve, fn _attacker, resolved_target ->
        send(test_pid, {:resolve_called, resolved_target})
        []
      end)

      capture_log(fn ->
        assert {:error, :invalid_target} = Combat.execute_attack(stats, player_state, 3001)
      end)

      refute_received {:resolve_called, _}
      refute_received {:"$gen_cast", {:inventory, {:break_equip, _}}}
      refute_received {:"$gen_cast", {:unit, {:apply_damage, _, _, _metadata}}}
    end
  end

  describe "execute_attack/3 versus player targets" do
    setup do
      {stats, player_state} = dagger_player()
      target_state = %{player_state | character_id: 3001}

      stub(MapFlags, :get, fn
        "prontera", :pvp -> true
        _map_name, _flag -> false
      end)

      stub(DamageCalculator, :calculate_damage, fn _attacker, _defender, _opts ->
        {:ok, %{damage: 50, is_critical: false}}
      end)

      stub(Passives, :attack_procs, fn _player -> %{} end)

      stub(Broadcast, :to_in_range, fn _map_name, _x, _y, _range, packet ->
        send(self(), {:packet, packet})
        :ok
      end)

      :rand.seed(:exsss, {100, 200, 300})
      %{player_state: player_state, stats: stats, target_state: target_state}
    end

    test "a hostile player takes primary-swing damage on a :pvp map",
         %{player_state: player_state, stats: stats, target_state: target_state} do
      target_pid = start_relay()

      stub(UnitRegistry, :get_unit, fn
        :mob, 3001 -> {:error, :not_found}
        :player, 3001 -> {:ok, {PlayerState, target_state, target_pid}}
      end)

      stub(UnitRegistry, :get_player_pid, fn 3001 -> {:ok, target_pid} end)

      capture_log(fn ->
        assert Combat.execute_attack(stats, player_state, 3001) == :ok
      end)

      assert_receive {:relayed,
                      {:"$gen_cast", {:unit, {:apply_damage, 50, {:player, 1001}, _metadata}}}}

      assert_receive {:packet, %DamageDealt{src_id: 1001, target_id: 3001, damage: 50}}
      refute_received {:relayed, {:"$gen_cast", {:inventory, {:break_equip, _}}}}
    end

    test "differently-affiliated players fight on a :gvg map",
         %{player_state: player_state, stats: stats, target_state: target_state} do
      target_pid = start_relay()

      stub(MapFlags, :get, fn
        "prontera", :gvg -> true
        _map_name, _flag -> false
      end)

      stub(MapFlags, :gvg?, fn map_name -> map_name == "prontera" end)
      stub(MapFlags, :gvg2?, fn map_name -> map_name == "prontera" end)

      stub(UnitRegistry, :get_unit, fn
        :mob, 3001 -> {:error, :not_found}
        :player, 3001 -> {:ok, {PlayerState, target_state, target_pid}}
        :player, 1001 -> {:ok, {PlayerState, player_state, self()}}
      end)

      stub(UnitRegistry, :get_player_pid, fn 3001 -> {:ok, target_pid} end)

      capture_log(fn ->
        assert Combat.execute_attack(stats, player_state, 3001) == :ok
      end)

      assert_receive {:relayed,
                      {:"$gen_cast", {:unit, {:apply_damage, 40, {:player, 1001}, _metadata}}}}

      assert_receive {:packet, %DamageDealt{src_id: 1001, target_id: 3001, damage: 40}}
    end

    test "a target break decision for a player victim casts to the victim session",
         %{player_state: player_state, stats: stats, target_state: target_state} do
      target_pid = start_relay(2)

      stub(UnitRegistry, :get_unit, fn
        :mob, 3001 -> {:error, :not_found}
        :player, 3001 -> {:ok, {PlayerState, target_state, target_pid}}
      end)

      stub(UnitRegistry, :get_player_pid, fn 3001 -> {:ok, target_pid} end)

      stub(EquipBreak, :resolve, fn _attacker, {:player, 3001, _victim_stats} ->
        [{:target, :weapon}]
      end)

      capture_log(fn ->
        assert Combat.execute_attack(stats, player_state, 3001) == :ok
      end)

      assert_receive {:relayed,
                      {:"$gen_cast", {:unit, {:apply_damage, 50, {:player, 1001}, _metadata}}}}

      assert_receive {:relayed, {:"$gen_cast", {:inventory, {:break_equip, :weapon}}}}
    end
  end

  describe "execute_attack/3 splash player hits" do
    test "a splash second hit damages a nearby player and broadcasts its attack packet" do
      test_pid = self()

      {stats, player_state} = dagger_player()

      flag = BattleFlags.build(:weapon, :short, false)
      vanish = %{{:hp_vanish_rate, flag} => 1_000, {:hp_vanish_percent, flag} => 5}

      stats = %{
        stats
        | modifiers: %{
            stats.modifiers
            | equipment: Map.put(vanish, :splash_range, 3)
          }
      }

      player_state = %{player_state | stats: stats}

      target_state = %{player_state | character_id: 3001}
      mob_target = combatant(2001, :mob)
      mob_state = living_mob_state(mob_target, 150, 150)

      stub(MapFlags, :get, fn
        "prontera", :pvp -> true
        _map_name, _flag -> false
      end)

      stub(UnitRegistry, :get_unit, fn
        :mob, 2001 -> {:ok, {FakeUnit, mob_state, test_pid}}
        :player, 3001 -> {:ok, {PlayerState, target_state, test_pid}}
      end)

      stub(UnitRegistry, :get_player_pid, fn
        3001 -> {:ok, test_pid}
        _ -> {:error, :not_found}
      end)

      stub(SpatialIndex, :get_unit_position, fn :mob, 2001 ->
        {:ok, {150, 150, "prontera"}}
      end)

      stub(SpatialIndex, :get_all_units_in_range, fn _map_name, _cx, _cy, _radius ->
        [{:player, 3001}]
      end)

      stub(DamageCalculator, :calculate_damage, fn _attacker, _defender, _opts ->
        {:ok, %{damage: 50, is_critical: false}}
      end)

      stub(DamageCalculator, :calculate_damage, fn _attacker, _defender ->
        {:ok, %{damage: 50, is_critical: false}}
      end)

      stub(Passives, :attack_procs, fn _player -> %{} end)

      stub(Broadcast, :to_in_range, fn _map_name, _x, _y, _range, packet ->
        send(test_pid, {:packet, packet})
        :ok
      end)

      capture_log(fn ->
        assert Combat.execute_attack(stats, player_state, 2001) == :ok
      end)

      # The primary swing lands on the mob; the equipment splash reaches the
      # player exactly once.
      assert_receive {:packet,
                      %SkillDamage{
                        skill_id: 0,
                        src_id: 1001,
                        target_id: 3001,
                        damage: 50,
                        type: 5,
                        level_display: :SKILL_LEVEL_DISPLAY_UNLEVELED
                      }}

      assert_receive {:"$gen_cast", {:unit, {:apply_damage, 50, {:player, 1001}, _metadata}}}
      assert_received {:"$gen_cast", {:unit, {:apply_vanish, 5, 0, {:player, 1001}}}}
      refute_received {:"$gen_cast", {:unit, {:apply_damage, _, _, _metadata}}}
    end

    test "a splash second hit rolls the swing's equipment breaks for its own target" do
      test_pid = self()

      {stats, player_state} = dagger_player()

      stats = %{
        stats
        | modifiers: %{
            stats.modifiers
            | equipment: %{splash_range: 3}
          }
      }

      player_state = %{player_state | stats: stats}

      target_state = %{player_state | character_id: 3001}
      mob_target = combatant(2001, :mob)
      mob_state = living_mob_state(mob_target, 150, 150)

      stub(MapFlags, :get, fn
        "prontera", :pvp -> true
        _map_name, _flag -> false
      end)

      stub(UnitRegistry, :get_unit, fn
        :mob, 2001 -> {:ok, {FakeUnit, mob_state, test_pid}}
        :player, 3001 -> {:ok, {PlayerState, target_state, test_pid}}
      end)

      stub(UnitRegistry, :get_player_pid, fn
        3001 -> {:ok, test_pid}
        _ -> {:error, :not_found}
      end)

      stub(SpatialIndex, :get_unit_position, fn :mob, 2001 ->
        {:ok, {150, 150, "prontera"}}
      end)

      stub(SpatialIndex, :get_all_units_in_range, fn _map_name, _cx, _cy, _radius ->
        [{:player, 3001}]
      end)

      stub(DamageCalculator, :calculate_damage, fn _attacker, _defender, _opts ->
        {:ok, %{damage: 50, is_critical: false}}
      end)

      stub(DamageCalculator, :calculate_damage, fn _attacker, _defender ->
        {:ok, %{damage: 50, is_critical: false}}
      end)

      stub(Passives, :attack_procs, fn _player -> %{} end)

      stub(Broadcast, :to_in_range, fn _map_name, _x, _y, _range, _packet -> :ok end)

      stub(EquipBreak, :resolve, fn
        %{wearer: %Combatant{unit_id: 1001}}, {:player, 3001, _stats} -> [{:target, :weapon}]
        _context, _target -> []
      end)

      capture_log(fn ->
        assert Combat.execute_attack(stats, player_state, 2001) == :ok
      end)

      assert_receive {:"$gen_cast", {:inventory, {:break_equip, :weapon}}}
    end
  end

  test "target relay remains available when damage dispatch is delayed" do
    target_pid = start_relay()
    monitor = Process.monitor(target_pid)

    refute_receive {:DOWN, ^monitor, :process, ^target_pid, _reason}, 1_100

    PlayerSession.apply_damage(target_pid, 50, {:player, 1001})

    assert_receive {:relayed,
                    {:"$gen_cast", {:unit, {:apply_damage, 50, {:player, 1001}, _metadata}}}}
  end

  # Keep the target alive until its casts arrive; test supervision handles cleanup.
  defp start_relay(remaining \\ 1) do
    test_pid = self()
    start_supervised!({Task, fn -> relay(test_pid, remaining) end})
  end

  defp relay(_test_pid, 0), do: :ok

  defp relay(test_pid, remaining) do
    receive do
      msg -> send(test_pid, {:relayed, msg})
    end

    relay(test_pid, remaining - 1)
  end

  describe "apply_heal/4" do
    test "sends {:apply_heal, amount, source_id} to the player's session" do
      id = System.unique_integer([:positive])
      DirectoryHelpers.receive_as(id)

      Combat.apply_heal(:player, id, 500, 1001)

      assert_receive {:combat, {:apply_heal, 500, 1001}}
    end

    test "player heal with a nil source_id is still sent" do
      id = System.unique_integer([:positive])
      DirectoryHelpers.receive_as(id)

      Combat.apply_heal(:player, id, 300, nil)

      assert_receive {:combat, {:apply_heal, 300, nil}}
    end

    test "resolves the target mob's pid via UnitRegistry and heals via MobSession.heal/2" do
      test_pid = self()

      stub(UnitRegistry, :get_unit, fn :mob, 2_001 -> {:ok, {MobState, %{}, test_pid}} end)

      expect(MobSession, :heal, fn pid, amount ->
        send(test_pid, {:healed, pid, amount})
        :ok
      end)

      assert Combat.apply_heal(:mob, 2_001, 500, 1001) == :ok
      assert_receive {:healed, ^test_pid, 500}
    end

    test "a mob that no longer exists is a silent no-op" do
      stub(UnitRegistry, :get_unit, fn :mob, 2_002 -> {:error, :not_found} end)
      reject(&MobSession.heal/2)

      assert Combat.apply_heal(:mob, 2_002, 500, 1001) == :ok
    end
  end

  describe "deal_damage/4" do
    test "returns error for non-existent target" do
      {result, _log} =
        with_log(fn ->
          Combat.deal_damage(99_999, 100, :neutral, :status_effect)
        end)

      assert {:error, :target_not_found} = result
    end

    test "accepts valid parameters" do
      {result, _log} =
        with_log(fn ->
          Combat.deal_damage(1, 100, :fire, :status_effect)
        end)

      assert match?({:error, :target_not_found}, result)
    end
  end

  describe "execute_skill_attack/3 hit_divisions" do
    setup do
      attacker = combatant(1001, :player)
      target = combatant(2001, :mob)
      player_state = %FakeUnit{combatant: attacker, x: 150, y: 150}
      target_state = living_mob_state(target, 150, 150)

      stub(UnitRegistry, :get_unit, fn :mob, 2001 -> {:ok, {FakeUnit, target_state, self()}} end)
      stub(SpatialIndex, :get_unit_position, fn :mob, 2001 -> {:ok, {150, 150, "prontera"}} end)

      stub(DamageCalculator, :calculate_damage, fn _a, _d, opts ->
        assert opts[:skill_id] == 7
        {:ok, %{damage: 50, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

      %{player_state: player_state}
    end

    test "repeats one calculation over positive divisions and delivers once",
         %{player_state: player_state} do
      expect(DamageCalculator, :calculate_damage, 1, fn _a, _d, _opts ->
        {:ok, %{damage: 50, is_critical: false}}
      end)

      expect(MobSession, :apply_damage, 1, fn _pid, 100, _attacker_id, _metadata -> :ok end)

      assert :ok =
               Combat.execute_skill_attack(player_state, 2001,
                 skill_id: 7,
                 skill_level: 1,
                 skill_ratio: 100,
                 hit_divisions: 2
               )
    end

    test "defaults to a single hit when hit_divisions is absent", %{player_state: player_state} do
      expect(MobSession, :apply_damage, 1, fn _pid, _damage, _attacker_id, _metadata -> :ok end)

      assert :ok =
               Combat.execute_skill_attack(player_state, 2001,
                 skill_id: 7,
                 skill_level: 1,
                 skill_ratio: 100
               )
    end

    test "hit_divisions: 1 is identical to absent hit_divisions", %{player_state: player_state} do
      expect(MobSession, :apply_damage, 1, fn _pid, _damage, _attacker_id, _metadata -> :ok end)

      assert :ok =
               Combat.execute_skill_attack(player_state, 2001,
                 skill_id: 7,
                 skill_level: 1,
                 skill_ratio: 100,
                 hit_divisions: 1
               )
    end

    test "forwards a physical base damage override into the ordinary calculator", %{
      player_state: player_state
    } do
      expect(DamageCalculator, :calculate_damage, fn _attacker, _target, opts ->
        assert opts[:base_damage] == 40_000
        assert opts[:skill_ratio] == 300
        {:ok, %{damage: 120_000, is_critical: false}}
      end)

      expect(MobSession, :apply_damage, fn _pid, 120_000, _attacker_id, _metadata -> :ok end)

      assert :ok =
               Combat.execute_skill_attack(player_state, 2001,
                 skill_id: 7,
                 skill_level: 3,
                 base_damage: 40_000,
                 skill_ratio: 300,
                 skip_crit: true
               )
    end
  end

  describe "execute_skill_attack/3 hit result" do
    setup do
      stub(SpatialIndex, :get_unit_position, fn :mob, 2001 -> {:ok, {150, 150, "prontera"}} end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      :ok
    end

    test "report_hit: true reports a connected hit and applies damage" do
      attacker = combatant(1001, :player, hit: 200)
      target = combatant(2001, :mob, flee: 0)
      player_state = %FakeUnit{combatant: attacker, x: 150, y: 150}
      target_state = living_mob_state(target, 150, 150)

      stub(UnitRegistry, :get_unit, fn :mob, 2001 -> {:ok, {FakeUnit, target_state, self()}} end)

      stub(DamageCalculator, :calculate_damage, fn _a, _d, _opts ->
        {:ok, %{damage: 50, is_critical: false}}
      end)

      expect(MobSession, :apply_damage, fn _pid, _damage, _attacker_id, _metadata -> :ok end)

      assert {:ok, %{hit?: true}} =
               Combat.execute_skill_attack(player_state, 2001,
                 skill_id: 7,
                 skill_level: 1,
                 skill_ratio: 100,
                 report_hit: true
               )
    end

    test "report_hit: true reports a dodged hit and applies no damage" do
      attacker = combatant(1001, :player, hit: 0)
      target = combatant(2001, :mob, flee: 300)
      player_state = %FakeUnit{combatant: attacker, x: 150, y: 150}
      target_state = living_mob_state(target, 150, 150)

      stub(UnitRegistry, :get_unit, fn :mob, 2001 -> {:ok, {FakeUnit, target_state, self()}} end)
      stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :miss end)
      reject(&DamageCalculator.calculate_damage/3)
      reject(&MobSession.apply_damage/4)

      assert {:ok, %{hit?: false}} =
               Combat.execute_skill_attack(player_state, 2001,
                 skill_id: 7,
                 skill_level: 1,
                 skill_ratio: 100,
                 report_hit: true
               )
    end

    test "without report_hit a connected hit still returns plain :ok" do
      attacker = combatant(1001, :player, hit: 200)
      target = combatant(2001, :mob, flee: 0)
      player_state = %FakeUnit{combatant: attacker, x: 150, y: 150}
      target_state = living_mob_state(target, 150, 150)

      stub(UnitRegistry, :get_unit, fn :mob, 2001 -> {:ok, {FakeUnit, target_state, self()}} end)

      stub(DamageCalculator, :calculate_damage, fn _a, _d, _opts ->
        {:ok, %{damage: 50, is_critical: false}}
      end)

      expect(MobSession, :apply_damage, fn _pid, _damage, _attacker_id, _metadata -> :ok end)

      assert :ok =
               Combat.execute_skill_attack(player_state, 2001,
                 skill_id: 7,
                 skill_level: 1,
                 skill_ratio: 100
               )
    end
  end

  describe "execute_skill_attack/3 hit_rate_bonus_pct" do
    setup do
      stub(SpatialIndex, :get_unit_position, fn :mob, 2001 -> {:ok, {150, 150, "prontera"}} end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      :ok
    end

    test "a skill accuracy bonus reaches the roll separately from the persistent bonus" do
      attacker = combatant(1001, :player, hit_rate_bonus_pct: 20)
      target = combatant(2001, :mob)
      player_state = %FakeUnit{combatant: attacker, x: 150, y: 150}
      target_state = living_mob_state(target, 150, 150)

      stub(UnitRegistry, :get_unit, fn :mob, 2001 -> {:ok, {FakeUnit, target_state, self()}} end)

      expect(HitCalculations, :calculate_hit_result, fn attacker_stats, _defender_stats ->
        # Kept apart so the two compound on the raw rate instead of summing.
        assert attacker_stats.skill_hit_rate_bonus_pct == 35
        assert attacker_stats.hit_rate_bonus_pct == 20
        :miss
      end)

      assert :ok =
               Combat.execute_skill_attack(player_state, 2001,
                 skill_id: 55,
                 skill_level: 7,
                 hit_rate_bonus_pct: 35
               )
    end

    test "a stunned target is hit at a hopeless hit rate" do
      setup_ets_tables(%{})
      attacker = combatant(1001, :player, hit: 0)
      target = combatant(2001, :mob, flee: 1000)
      player_state = %FakeUnit{combatant: attacker, x: 150, y: 150}
      target_state = living_mob_state(target, 150, 150)

      stub(UnitRegistry, :get_unit, fn :mob, 2001 -> {:ok, {FakeUnit, target_state, self()}} end)

      stub(DamageCalculator, :calculate_damage, fn _a, _d, _opts ->
        {:ok, %{damage: 50, is_critical: false}}
      end)

      expect(MobSession, :apply_damage, fn _pid, _damage, _attacker_id, _metadata -> :ok end)
      :ok = StatusStorage.apply_status(:mob, 2001, :sc_stun, [])

      assert {:ok, %{hit?: true}} =
               Combat.execute_skill_attack(player_state, 2001,
                 skill_id: 7,
                 skill_level: 1,
                 skill_ratio: 100,
                 report_hit: true
               )
    end

    test "a relative bonus scales a nonzero raw hit rate up to a guaranteed hit" do
      # hit 180, flee 160 -> 20% raw; a +400% relative bonus scales it to
      # 20 * (100 + 400) / 100 = 100%, a guaranteed hit.
      attacker = combatant(1001, :player, hit: 180)
      target = combatant(2001, :mob, flee: 160)
      player_state = %FakeUnit{combatant: attacker, x: 150, y: 150}
      target_state = living_mob_state(target, 150, 150)

      stub(UnitRegistry, :get_unit, fn :mob, 2001 -> {:ok, {FakeUnit, target_state, self()}} end)

      stub(DamageCalculator, :calculate_damage, fn _a, _d, _opts ->
        {:ok, %{damage: 50, is_critical: false}}
      end)

      expect(MobSession, :apply_damage, fn _pid, _damage, _attacker_id, _metadata -> :ok end)

      assert {:ok, %{hit?: true}} =
               Combat.execute_skill_attack(player_state, 2001,
                 skill_id: 7,
                 skill_level: 1,
                 skill_ratio: 100,
                 hit_rate_bonus_pct: 400,
                 report_hit: true
               )
    end
  end

  describe "execute_skill_attack/3 projectile line of sight" do
    # The cast-end walk-path refusal is the interpreter's (it applies to every
    # damage cast), so the combat layer no longer re-checks the line.
    test "a ranged physical skill does not re-check the cast line here" do
      stub(Cell, :blocks_projectiles?, fn "prontera", x, y -> {x, y} == {150, 151} end)

      attacker = combatant(1001, :player, attack_range: 5, position: {150, 150})
      target = combatant(2001, :mob, position: {150, 153})
      player_state = %FakeUnit{combatant: attacker, x: 150, y: 150}
      target_state = living_mob_state(target, 150, 153)

      stub(UnitRegistry, :get_unit, fn :mob, 2001 -> {:ok, {FakeUnit, target_state, self()}} end)
      stub(SpatialIndex, :get_unit_position, fn :mob, 2001 -> {:ok, {150, 153, "prontera"}} end)

      stub(DamageCalculator, :calculate_damage, fn _a, _d, _opts ->
        {:ok, %{damage: 50, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      stub(MobSession, :apply_damage, fn _pid, _damage, _attacker_id, _metadata -> :ok end)

      assert :ok =
               Combat.execute_skill_attack(player_state, 2001,
                 skill_id: 7,
                 skill_level: 1,
                 skill_ratio: 100
               )
    end

    test "a melee physical skill on an adjacent target ignores projectile blocking" do
      stub(Cell, :blocks_projectiles?, fn _map, _x, _y -> true end)

      attacker = combatant(1001, :player, attack_range: 1, position: {150, 150})
      target = combatant(2001, :mob, position: {151, 150})
      player_state = %FakeUnit{combatant: attacker, x: 150, y: 150}
      target_state = living_mob_state(target, 151, 150)

      stub(UnitRegistry, :get_unit, fn :mob, 2001 -> {:ok, {FakeUnit, target_state, self()}} end)
      stub(SpatialIndex, :get_unit_position, fn :mob, 2001 -> {:ok, {151, 150, "prontera"}} end)

      stub(DamageCalculator, :calculate_damage, fn _a, _d, _opts ->
        {:ok, %{damage: 50, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      stub(MobSession, :apply_damage, fn _pid, _damage, _attacker_id, _metadata -> :ok end)

      assert :ok =
               Combat.execute_skill_attack(player_state, 2001,
                 skill_id: 7,
                 skill_level: 1,
                 skill_ratio: 100
               )
    end
  end

  describe "execute_mob_attack/2 projectile line of sight" do
    setup do
      target = combatant(2001, :player, position: {150, 153})
      target_state = %FakeUnit{combatant: target, stats: target, x: 150, y: 153}

      stub(UnitRegistry, :get_player_pid, fn 2001 -> {:ok, self()} end)

      stub(UnitRegistry, :get_unit, fn :player, 2001 ->
        {:ok, {FakeUnit, target_state, self()}}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      :ok
    end

    test "a ranged mob attack blocked by a projectile-blocking cell fails" do
      stub(Cell, :blocks_projectiles?, fn "prontera", x, y -> {x, y} == {150, 151} end)

      mob = combatant(3001, :mob, attack_range: 5, position: {150, 150})
      mob_state = %FakeUnit{combatant: mob, x: 150, y: 150}

      reject(&PlayerSession.apply_damage/4)

      assert {:error, :projectile_blocked} = Combat.execute_mob_attack(mob_state, 2001)
    end

    test "a melee mob attack on an adjacent target ignores projectile blocking" do
      stub(Cell, :blocks_projectiles?, fn _map, _x, _y -> true end)

      adjacent = combatant(2001, :player, position: {151, 150})
      adjacent_state = %FakeUnit{combatant: adjacent, stats: adjacent, x: 151, y: 150}

      stub(UnitRegistry, :get_unit, fn :player, 2001 ->
        {:ok, {FakeUnit, adjacent_state, self()}}
      end)

      stub(DamageCalculator, :calculate_damage, fn _a, _d ->
        {:ok, %{damage: 10, is_critical: false}}
      end)

      stub(PlayerSession, :apply_damage, fn _pid, _damage, _attacker_id, _metadata -> :ok end)

      mob = combatant(3001, :mob, attack_range: 1, position: {150, 150})
      mob_state = %FakeUnit{combatant: mob, x: 150, y: 150}

      reject(&StatusInterpreter.on_committed_action/3)
      assert :ok = Combat.execute_mob_attack(mob_state, 2001)
    end
  end

  describe "execute_mob_attack/2 pre-damage absorption" do
    setup do
      target = combatant(2001, :player, position: {151, 150})
      target_state = %FakeUnit{combatant: target, stats: target, x: 151, y: 150}

      stub(UnitRegistry, :get_player_pid, fn 2001 -> {:ok, self()} end)

      stub(UnitRegistry, :get_unit, fn :player, 2001 ->
        {:ok, {FakeUnit, target_state, self()}}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

      stub(DamageCalculator, :calculate_damage, fn _a, _d ->
        {:ok, %{damage: 10, is_critical: false}}
      end)

      :ok
    end

    test "mob melee runs through absorption without consulting player equipment coma" do
      test_pid = self()

      reject(&EquipComa.trigger?/2)
      reject(&PlayerSession.apply_coma/2)

      expect(StatusInterpreter, :absorb_hit, fn :player, 2001, 10, hit_info ->
        send(test_pid, {:hit_info, hit_info})
        {3, :hit}
      end)

      expect(PlayerSession, :apply_damage, fn _pid, damage, {:mob, 3001}, _metadata ->
        send(test_pid, {:applied, damage})
        :ok
      end)

      mob = combatant(3001, :mob, attack_range: 1, position: {150, 150})
      mob_state = %FakeUnit{combatant: mob, x: 150, y: 150}

      assert :ok = Combat.execute_mob_attack(mob_state, 2001)

      assert_received {:applied, 3}

      assert_received {:hit_info,
                       %{
                         dmg_type: :physical,
                         is_short: true,
                         skill_id: nil,
                         from_caster?: true
                       }}
    end

    test "mob normal attacks use the range 3 and 4 boundary" do
      stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)

      stub(StatusInterpreter, :absorb_hit, fn :player, 2001, damage, hit_info ->
        send(self(), {:range_class, hit_info.is_short})
        {damage, :hit}
      end)

      stub(PlayerSession, :apply_damage, fn _, _, _, _ -> :ok end)

      for {range, short?} <- [{3, true}, {4, false}] do
        mob = combatant(3001, :mob, attack_range: range, position: {150, 150})
        assert :ok = Combat.execute_mob_attack(%FakeUnit{combatant: mob, x: 150, y: 150}, 2001)
        assert_received {:range_class, ^short?}
      end
    end

    test "a ranged mob attack is marked long-range in hit_info" do
      test_pid = self()

      expect(StatusInterpreter, :absorb_hit, fn :player, 2001, 10, hit_info ->
        send(test_pid, {:hit_info, hit_info})
        {10, :hit}
      end)

      stub(PlayerSession, :apply_damage, fn _pid, _damage, _attacker_id, _metadata -> :ok end)

      mob = combatant(3001, :mob, attack_range: 5, position: {150, 150})
      mob_state = %FakeUnit{combatant: mob, x: 150, y: 150}

      assert :ok = Combat.execute_mob_attack(mob_state, 2001)

      assert_received {:hit_info, %{is_short: false, dmg_type: :physical}}
    end

    test "an intercepting target status ends the mob swing before damage" do
      stub(StatusInterpreter, :before_weapon_hit, fn :player, 2001, attack_info ->
        send(self(), {:intercept_probe, attack_info})
        {:intercept, :caught}
      end)

      reject(&PlayerSession.apply_damage/4)

      mob =
        3001
        |> combatant(:mob, attack_range: 1, position: {150, 150})
        |> Map.put(:element, {:poison, 1})

      mob_state = %FakeUnit{combatant: mob, x: 150, y: 150}

      assert :intercepted = Combat.execute_mob_attack(mob_state, 2001)

      assert_received {:intercept_probe,
                       %{
                         attacker: {:mob, 3001},
                         target: {:player, 2001},
                         attacker_boss?: false,
                         attacker_root_level: 5,
                         basic_attack?: true,
                         element: :poison,
                         distance: 1
                       }}
    end
  end

  describe "on-hit equipment status infliction wiring" do
    test "a landed player auto-attack rolls the attacker's bAddEff against the mob" do
      test_pid = self()

      attacker =
        1001
        |> combatant(:player)
        |> Map.put(
          :equip_modifiers,
          CombatTestHelper.equip_modifiers(%{{:add_eff, :sc_stun} => 10_000})
        )

      target = combatant(2001, :mob)
      player_state = %FakeUnit{combatant: attacker, x: 150, y: 150}
      target_state = living_mob_state(target, 150, 150)

      stub(UnitRegistry, :get_unit, fn :mob, 2001 -> {:ok, {FakeUnit, target_state, self()}} end)
      stub(SpatialIndex, :get_unit_position, fn :mob, 2001 -> {:ok, {150, 150, "prontera"}} end)

      stub(DamageCalculator, :calculate_damage, fn _a, _d, _opts ->
        {:ok, %{damage: 50, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn _m, _x, _y, _r, _p -> :ok end)
      stub(Passives, :attack_procs, fn _ -> %{} end)
      stub(MobSession, :apply_damage, fn _pid, _d, _a, _metadata -> :ok end)

      expect(StatusInterpreter, :apply_status, fn :mob, 2001, :sc_stun, params ->
        send(test_pid, {:on_hit, params})
        :ok
      end)

      capture_log(fn ->
        assert Combat.execute_attack(attacker, player_state, 2001) == :ok
      end)

      assert_received {:on_hit, params}
      assert params[:caster_id] == 1001
      assert params[:source_type] == :player
    end

    test "a landed mob attack rolls the player's bAddEffWhenHit back against the mob" do
      test_pid = self()

      target =
        2001
        |> combatant(:player, position: {151, 150})
        |> Map.put(
          :equip_modifiers,
          CombatTestHelper.equip_modifiers(%{{:add_eff_when_hit, :sc_freeze} => 10_000})
        )

      target_state = %FakeUnit{combatant: target, stats: target, x: 151, y: 150}

      stub(UnitRegistry, :get_player_pid, fn 2001 -> {:ok, self()} end)

      stub(UnitRegistry, :get_unit, fn :player, 2001 ->
        {:ok, {FakeUnit, target_state, self()}}
      end)

      stub(Broadcast, :to_in_range, fn _m, _x, _y, _r, _p -> :ok end)
      stub(StatusInterpreter, :absorb_hit, fn :player, 2001, dmg, _hit_info -> {dmg, :hit} end)
      stub(PlayerSession, :apply_damage, fn _pid, _d, _a, _metadata -> :ok end)

      stub(DamageCalculator, :calculate_damage, fn _a, _d ->
        {:ok, %{damage: 10, is_critical: false}}
      end)

      expect(StatusInterpreter, :apply_status, fn :mob, 3001, :sc_freeze, params ->
        send(test_pid, {:on_hit, params})
        :ok
      end)

      mob = combatant(3001, :mob, attack_range: 1, position: {150, 150})
      mob_state = %FakeUnit{combatant: mob, x: 150, y: 150}

      assert :ok = Combat.execute_mob_attack(mob_state, 2001)

      assert_received {:on_hit, params}
      assert params[:caster_id] == 3001
      assert params[:source_type] == :mob
    end
  end
end
