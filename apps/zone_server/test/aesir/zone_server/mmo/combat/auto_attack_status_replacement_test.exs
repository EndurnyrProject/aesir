defmodule Aesir.ZoneServer.Mmo.Combat.AutoAttackStatusReplacementTest do
  @moduledoc """
  Coverage for the status-driven basic-attack replacement seam: a status
  implementing `attack_replacement/3` turns the holder's ordinary swing into a
  skill attack when no learned passive replacement procs first, returns a plain `:ok`
  (no combo stage), and may skip the hit/flee roll with `ignore_flee`.
  """
  use ExUnit.Case, async: true
  use Mimic
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]

  import ExUnit.CaptureLog
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.EquipBreak
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.MobManagement.MobMode
  alias Aesir.ZoneServer.Mmo.Skill.Passives
  alias Aesir.ZoneServer.Mmo.Skills.Monk.MoTripleattack
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Autoguard
  alias Aesir.ZoneServer.Mmo.StatusEffect.Helpers
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  defmodule TestReplacement do
    @moduledoc false
    use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
      id: :sc_test_attack_replacement,
      no_dispel: false,
      no_clear_buff: false,
      properties: [:buff]

    @impl true
    def attack_replacement(_target, %{val1: level}, _context) do
      {:skill_attack,
       [
         skill_id: 9_999,
         skill_level: level,
         skill_ratio: 300,
         ignore_flee: true,
         skip_crit: true
       ]}
    end
  end

  defmodule FakeUnit do
    @moduledoc false
    defstruct [:combatant, :stats, :x, :y]

    def to_combatant(%__MODULE__{combatant: combatant}), do: combatant
  end

  @attacker_id 41_001
  @target_id 42_001

  setup :set_mimic_from_context
  setup :disable_delay
  setup :verify_on_exit!

  setup do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    Registry.register_module(TestReplacement)
    stub(EquipBreak, :resolve, fn _attacker, _target -> [] end)
    stub(Passives, :steal_proc, fn _player -> 0 end)
    stub(Passives, :attack_procs, fn _player -> %{} end)
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    stub(MobSession, :apply_damage, fn _pid, _damage, _attacker_id, _metadata -> :ok end)

    target = target_combatant()

    player_state =
      build(:player_state,
        character_id: @attacker_id,
        stats: %{
          combat_stats: %{
            atk: 0,
            def: 0,
            hit: 200,
            flee: 0,
            perfect_dodge: 0,
            critical: 0,
            passive_atk: 0
          },
          derived_stats: %{aspd: 150}
        }
      )

    target_state =
      build(:mob_state, instance_id: @target_id, map_name: "prontera", x: 150, y: 150, hp: 100)

    stub(MobState, :to_combatant, fn ^target_state -> target end)

    stub(UnitRegistry, :get_unit, fn :mob, @target_id ->
      {:ok, {FakeUnit, target_state, self()}}
    end)

    stub(UnitRegistry, :get_unit_info, fn :player, @attacker_id -> {:ok, %{stats: %{}}} end)

    stub(SpatialIndex, :get_unit_position, fn :mob, @target_id ->
      {:ok, {150, 150, "prontera"}}
    end)

    stub(DamageCalculator, :calculate_damage, fn _a, _d, _opts ->
      {:ok, %{damage: 75, is_critical: false}}
    end)

    %{attacker: player_state.stats, player_state: player_state}
  end

  describe "Interpreter.attack_replacement/2" do
    test "is :normal when the unit holds no implementing status" do
      assert StatusInterpreter.attack_replacement(:player, @attacker_id) == :normal
    end

    test "returns the first implementing status' replacement" do
      hold_replacement(3)

      assert {:skill_attack, opts} = StatusInterpreter.attack_replacement(:player, @attacker_id)
      assert opts[:skill_id] == 9_999
      assert opts[:skill_level] == 3
    end
  end

  describe "execute_attack/3 with a status replacement" do
    test "runs the skill attack and returns :ok without a combo stage",
         %{attacker: attacker, player_state: player_state} do
      hold_replacement(1)
      stub(Passives, :attack_replacement, fn _player -> :normal end)
      expect(MobSession, :apply_damage, fn _pid, 75, _attacker_id, _metadata -> :ok end)

      capture_log(fn ->
        assert :ok = Combat.execute_attack(attacker, player_state, @target_id)
      end)
    end

    test "a learned passive replacement that procs is rolled before the status one",
         %{attacker: attacker, player_state: player_state} do
      hold_replacement(1)

      stub(Passives, :attack_replacement, fn _player ->
        {:skill_attack, [skill_id: 263, skill_level: 5, skill_ratio: 200, skip_crit: true],
         :quadruple}
      end)

      stub(HitCalculations, :calculate_hit_result, fn _a, _t -> :hit end)

      assert {:ok, {:combo, :quadruple, _delay}} =
               Combat.execute_attack(attacker, player_state, @target_id)
    end

    test "ignore_flee skips the hit roll", %{attacker: attacker, player_state: player_state} do
      hold_replacement(1)
      reject(&HitCalculations.calculate_hit_result/2)
      expect(MobSession, :apply_damage, fn _pid, 75, _attacker_id, _metadata -> :ok end)

      capture_log(fn ->
        assert :ok = Combat.execute_attack(attacker, player_state, @target_id)
      end)
    end

    test "the passive replacement path is untouched without a status",
         %{attacker: attacker, player_state: player_state} do
      stub(Passives, :attack_replacement, fn _player ->
        {:skill_attack, [skill_id: 263, skill_level: 5, skill_ratio: 200, skip_crit: true],
         :quadruple}
      end)

      stub(HitCalculations, :calculate_hit_result, fn _a, _t -> :hit end)

      assert {:ok, {:combo, :quadruple, _delay}} =
               Combat.execute_attack(attacker, player_state, @target_id)
    end

    test "a fled replacement still lands the damage a fled attack deals, rolling once",
         %{attacker: attacker, player_state: player_state} do
      stub_passive_replacement()
      expect(HitCalculations, :calculate_hit_result, fn _a, _t -> :miss end)
      reject(&DamageCalculator.calculate_damage/3)

      stub(DamageCalculator, :calculate_fled_damage, fn _a, _d, _opts ->
        {:ok, %{damage: 10, is_critical: false}}
      end)

      expect(MobSession, :apply_damage, fn _pid, 10, _attacker_id, _metadata -> :ok end)

      assert {:ok, {:combo, :quadruple, _delay}} =
               Combat.execute_attack(attacker, player_state, @target_id)
    end

    test "a fled replacement that deals nothing stays a miss the target never blocks",
         %{attacker: attacker, player_state: player_state} do
      stub_passive_replacement()
      hold_guard(100)
      expect(HitCalculations, :calculate_hit_result, fn _a, _t -> :miss end)

      stub(DamageCalculator, :calculate_fled_damage, fn _a, _d, _opts ->
        {:ok, %{damage: 0, is_critical: false}}
      end)

      reject(&Autoguard.absorb_damage/4)
      reject(&MobSession.apply_damage/4)

      assert {:ok, {:combo, :quadruple, _delay}} =
               Combat.execute_attack(attacker, player_state, @target_id)
    end
  end

  describe "execute_attack/3 against a skill-immune target" do
    test "Triple Attack is refused before rolling: nothing lands or shows, only its skill delay",
         %{attacker: attacker, player_state: player_state} do
      skill_immune_target()
      stub_passive_replacement()
      reject(&HitCalculations.calculate_hit_result/2)
      reject(&MobSession.apply_damage/4)
      reject(&Broadcast.to_in_range/5)
      delay = MoTripleattack.delay(player_state, 5)

      assert {:ok, {:act_delay, ^delay}} =
               Combat.execute_attack(attacker, player_state, @target_id)
    end
  end

  describe "execute_attack/3 with Sacrifice" do
    setup do
      stub(Helpers, :deal_damage, fn {:player, @attacker_id}, _amount -> :ok end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet, _opts -> :ok end)

      stub(DamageCalculator, :calculate_damage_ignoring_defense, fn _a, _d, _opts ->
        {:ok, %{damage: 75, is_critical: false}}
      end)

      stub(UnitRegistry, :get_unit_info, fn
        :player, @attacker_id -> {:ok, %{stats: %{max_hp: 10_000}}}
        :mob, @target_id -> {:ok, %{stats: %{}}}
      end)

      :ok =
        StatusStorage.apply_status(:player, @attacker_id, :sc_sacrifice,
          val1: 5,
          val2: 5,
          state: %{remaining: 5}
        )

      :ok
    end

    test "the strike can be perfect-dodged and still spends the swing",
         %{attacker: attacker, player_state: player_state} do
      dodging = put_in(target_combatant().combat_stats.perfect_dodge, 1_000)
      stub(MobState, :to_combatant, fn _target_state -> dodging end)
      reject(&MobSession.apply_damage/4)

      assert :ok = Combat.execute_attack(attacker, player_state, @target_id)

      assert %{val2: 4} = StatusStorage.get_status(:player, @attacker_id, :sc_sacrifice)
    end

    test "a skill-immune target refuses the strike, which still spends the swing and the HP",
         %{attacker: attacker, player_state: player_state} do
      skill_immune_target()
      expect(Helpers, :deal_damage, fn {:player, @attacker_id}, 900 -> :ok end)
      reject(&MobSession.apply_damage/4)
      reject(&Broadcast.to_in_range/5)

      assert :ok = Combat.execute_attack(attacker, player_state, @target_id)

      assert %{val2: 4} = StatusStorage.get_status(:player, @attacker_id, :sc_sacrifice)
    end

    @tag game_mode: :renewal
    test "renewal: Guard never blocks the strike",
         %{attacker: attacker, player_state: player_state} do
      hold_guard(100)
      expect(MobSession, :apply_damage, fn _pid, 75, _attacker_id, _metadata -> :ok end)

      assert :ok = Combat.execute_attack(attacker, player_state, @target_id)
    end

    @tag game_mode: :pre_renewal
    test "classic: Guard blocks the strike after it connects, for nothing",
         %{attacker: attacker, player_state: player_state} do
      hold_guard(100)
      expect(MobSession, :apply_damage, fn _pid, 0, _attacker_id, _metadata -> :ok end)

      assert :ok = Combat.execute_attack(attacker, player_state, @target_id)

      assert %{val2: 4} = StatusStorage.get_status(:player, @attacker_id, :sc_sacrifice)
    end

    @tag game_mode: :pre_renewal
    test "classic: Guard rolls once for the strike, on its calculated damage",
         %{attacker: attacker, player_state: player_state} do
      hold_guard(0)

      expect(Autoguard, :absorb_damage, 1, fn _target, entry, %{damage: 75} = hit, _context ->
        assert hit.skill_id == 368
        {:ok, hit.damage, entry}
      end)

      expect(MobSession, :apply_damage, fn _pid, 75, _attacker_id, _metadata -> :ok end)

      assert :ok = Combat.execute_attack(attacker, player_state, @target_id)
    end
  end

  defp skill_immune_target do
    mob =
      build(:mob_state, instance_id: @target_id, map_name: "prontera", x: 150, y: 150, hp: 100)

    mob = put_in(mob.calculated.mode, MobMode.mask([:skill_immune]))
    target = target_combatant()

    stub(MobState, :to_combatant, fn _target_state -> target end)
    stub(UnitRegistry, :get_unit, fn :mob, @target_id -> {:ok, {FakeUnit, mob, self()}} end)
  end

  defp hold_guard(block_chance) do
    :ok =
      StatusStorage.apply_status(:mob, @target_id, :sc_autoguard,
        val1: 10,
        duration: 60_000,
        state: %{block_chance: block_chance}
      )
  end

  defp stub_passive_replacement do
    stub(Passives, :attack_replacement, fn _player ->
      {:skill_attack, [skill_id: 263, skill_level: 5, skill_ratio: 200, skip_crit: true],
       :quadruple}
    end)
  end

  defp hold_replacement(level) do
    :ok =
      StatusStorage.apply_status(:player, @attacker_id, :sc_test_attack_replacement,
        val1: level,
        duration: 60_000
      )
  end

  defp target_combatant do
    build(:mob_combatant,
      unit_id: @target_id,
      social_root: {:mob, @target_id},
      base_level: 1,
      str: 1,
      agi: 1,
      vit: 1,
      int: 1,
      dex: 1,
      luk: 1,
      combat_stats: %CombatStats{atk: 0, def: 0, hit: 200, flee: 0, perfect_dodge: 0},
      element: {:neutral, 1},
      race: :formless,
      weapon: %{type: :fist, element: :neutral, size: :medium},
      attack_range: 5,
      position: {150, 150},
      map_name: "prontera"
    )
  end
end
