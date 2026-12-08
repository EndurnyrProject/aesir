defmodule Aesir.ZoneServer.Mmo.Skill.InterpreterTest do
  use ExUnit.Case, async: false
  import Aesir.TestEtsSetup
  import Mimic
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Guild.Manager, as: GuildManager
  alias Aesir.ZoneServer.Guild.State, as: GuildState
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.GatType
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDefinition
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.Skill.CastTime
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Cost
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skill.Origin
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skill.Unit, as: SkillUnit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Id, as: SkillUnitId
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skills.Monk.Combo
  alias Aesir.ZoneServer.Mmo.Skills.Professor.PfHpconversion
  alias Aesir.ZoneServer.Mmo.Skills.Swordsman.SmProvoke
  alias Aesir.ZoneServer.Mmo.Skills.Wizard.WzQuagmire
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Suffragium
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.TestSupport.EnsembleSkill
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Inventory
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SpiritSpheres
  alias Aesir.ZoneServer.Unit.Player.Stats, as: PlayerStats
  alias Aesir.ZoneServer.Unit.Player.Stats.Equipment
  alias Aesir.ZoneServer.Unit.Player.Stats.Modifiers
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.BaseStats
  alias Aesir.ZoneServer.Unit.Stats.CurrentState
  alias Aesir.ZoneServer.Unit.Stats.DerivedStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :verify_on_exit!

  # An open map, so a player's reach has a line of sight to check. Tests that
  # need walls or a smaller map insert their own.
  setup do
    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", MapData.new("prontera", 400, 400)})
    :ok
  end

  defp mode_value(renewal, pre_renewal) do
    %{renewal: renewal, pre_renewal: pre_renewal}[GameMode.mode()]
  end

  defmodule FailingSkill do
    @behaviour Aesir.ZoneServer.Mmo.Skill.Active

    @impl true
    def cast(_game_state, _target, _level, _definition), do: {:error, :no_effect}

    @impl true
    def validate(_game_state, _target, _level, _definition), do: :ok
  end

  defmodule LocalEffectsSkill do
    @behaviour Aesir.ZoneServer.Mmo.Skill.Active

    @impl true
    def cast(game_state, _target, _level, _definition), do: {:local_effects, game_state, []}

    @impl true
    def validate(_game_state, _target, _level, _definition), do: :ok

    def __skill_capabilities__, do: [:active]
  end

  defmodule AfterEffectSkill do
    @behaviour Aesir.ZoneServer.Mmo.Skill.Active

    @impl true
    def cast(game_state, _target, _level, _definition),
      do: {:failed, game_state, :skill_failed, :after_effect}

    @impl true
    def validate(_game_state, _target, _level, _definition), do: :ok

    def __skill_capabilities__, do: [:active]
  end

  defmodule OriginAwareSkill do
    @behaviour Aesir.ZoneServer.Mmo.Skill.Active

    @impl true
    def cast(game_state, _target, _level, _definition) do
      send(self(), {:cast_origin, :fallback})
      {:ok, game_state}
    end

    @impl true
    def cast_with_origin(game_state, _target, _level, _definition, origin) do
      send(self(), {:cast_origin, origin})
      send(self(), {:skill_origin, Origin.current()})
      {:ok, game_state}
    end

    @impl true
    def validate(_game_state, _target, _level, _definition), do: :ok
  end

  defmodule OriginAwareAttackSkill do
    @behaviour Aesir.ZoneServer.Mmo.Skill.Active

    @impl true
    def cast(game_state, _target, _level, _definition) do
      Origin.mark_skill_attack()
      {:ok, game_state}
    end

    @impl true
    def validate(_game_state, _target, _level, _definition), do: :ok
  end

  defmodule InputAwareSkill do
    @behaviour Aesir.ZoneServer.Mmo.Skill.Active

    @impl true
    def cast(game_state, _target, _level, _definition) do
      send(self(), :ordinary_input_fallback)
      {:ok, game_state}
    end

    @impl true
    def cast_with_input(game_state, _target, _level, _definition, input) do
      send(self(), {:input_cast, input})
      {:ok, game_state}
    end

    @impl true
    def validate(_game_state, _target, _level, _definition), do: :ok
  end

  defmodule StaticCostSkill do
    @behaviour Aesir.ZoneServer.Mmo.Skill.Active

    @impl true
    def cast(game_state, _target, _level, _definition) do
      send(self(), {:cost_skill_sp, game_state.stats.current_state.sp})
      {:ok, game_state}
    end

    @impl true
    def validate(_game_state, _target, _level, _definition), do: :ok
  end

  defmodule DynamicCostSkill do
    @behaviour Aesir.ZoneServer.Mmo.Skill.Active

    alias Aesir.ZoneServer.Mmo.Skill.Cost

    @impl true
    def cast(game_state, _target, _level, _definition) do
      send(self(), {:cost_skill_sp, game_state.stats.current_state.sp})
      {:ok, game_state}
    end

    @impl true
    def validate(_game_state, _target, _level, _definition), do: :ok

    @impl true
    def dynamic_cost(_game_state, _target, _level, _definition) do
      sp = Process.get(:interpreter_test_dynamic_sp)
      send(self(), {:dynamic_cost_prepared, sp})
      %Cost{sp: sp}
    end
  end

  defmodule DeferredCostSkill do
    @behaviour Aesir.ZoneServer.Mmo.Skill.Active

    @impl true
    def cast(game_state, _target, _level, _definition),
      do: {:deferred, game_state, :spirit_action}

    @impl true
    def validate(_game_state, _target, _level, _definition), do: :ok
  end

  defmodule MalformedCostSkill do
    @behaviour Aesir.ZoneServer.Mmo.Skill.Active

    @impl true
    def cast(game_state, _target, _level, _definition) do
      send(self(), :malformed_cost_effect)
      {:ok, game_state}
    end

    @impl true
    def validate(_game_state, _target, _level, _definition), do: :ok

    @impl true
    def dynamic_cost(_game_state, _target, _level, _definition),
      do: Process.get(:interpreter_test_dynamic_cost)
  end

  defmodule ResourceChangingCostSkill do
    @behaviour Aesir.ZoneServer.Mmo.Skill.Active

    alias Aesir.ZoneServer.Unit.Player.SpiritSpheres

    @impl true
    def cast(game_state, _target, _level, _definition) do
      send(self(), :resource_changing_effect)
      {:ok, Map.put(game_state, :spirit_spheres, SpiritSpheres.new())}
    end

    @impl true
    def validate(_game_state, _target, _level, _definition), do: :ok
  end

  defmodule CompletionValidationSkill do
    @behaviour Aesir.ZoneServer.Mmo.Skill.Active

    @impl true
    def cast(game_state, _target, _level, _definition) do
      send(self(), :completion_validation_effect)
      {:ok, game_state}
    end

    @impl true
    def validate(_game_state, _target, _level, _definition) do
      if Process.get(:interpreter_test_allow_cast?, false),
        do: :ok,
        else: {:error, :requirements_changed}
    end
  end

  defmodule CastEndRequirementSkill do
    @behaviour Aesir.ZoneServer.Mmo.Skill.Active

    @impl true
    def cast(game_state, _target, _level, _definition) do
      send(self(), {:cost_skill_sp, game_state.stats.current_state.sp})
      {:ok, game_state}
    end

    @impl true
    def validate(_game_state, _target, _level, _definition), do: :ok

    @impl true
    def castend_requirement(_game_state, _target, _level, _definition) do
      send(self(), :castend_requirement_checked)
      Process.get(:interpreter_test_castend_requirement, :ok)
    end
  end

  defmodule SpentFailureSkill do
    @behaviour Aesir.ZoneServer.Mmo.Skill.Active

    @impl true
    def cast(game_state, _target, _level, _definition), do: {:failed, game_state, :no_effect}

    @impl true
    def validate(_game_state, _target, _level, _definition), do: :ok
  end

  defmodule DynamicDelaySkill do
    @behaviour Aesir.ZoneServer.Mmo.Skill.Active

    @impl true
    def cast(game_state, _target, _level, _definition), do: {:ok, game_state}

    @impl true
    def validate(_game_state, _target, _level, _definition), do: :ok

    @impl true
    def dynamic_after_cast_delay(_game_state, _target, _level, _definition),
      do: Process.get(:interpreter_test_delay)
  end

  defmodule DynamicCastTimeSkill do
    @behaviour Aesir.ZoneServer.Mmo.Skill.Active

    @impl true
    def cast(game_state, _target, _level, _definition), do: {:ok, game_state}

    @impl true
    def validate(_game_state, _target, _level, _definition), do: :ok

    @impl true
    def dynamic_cast_time(_game_state, _target, _level, definition) do
      if Process.get(:interpreter_test_no_cast?, false) do
        %{cast_time: -1, fixed_cast_time: 0}
      else
        table_or_instant(definition)
      end
    end

    defp table_or_instant(definition) do
      if Process.get(:interpreter_test_instant_cast?, false) do
        %{cast_time: 0, fixed_cast_time: 0}
      else
        %{
          cast_time: Enum.at(definition.cast_time, 0),
          fixed_cast_time: Enum.at(definition.fixed_cast_time, 0)
        }
      end
    end
  end

  defmodule ItemCastStageSkill do
    @moduledoc "Records the optional cast stages an item cast runs."

    @behaviour Aesir.ZoneServer.Mmo.Skill.Active

    @impl true
    def cast(game_state, _target, _level, _definition), do: {:ok, game_state}

    @impl true
    def validate(_game_state, _target, _level, _definition) do
      send(self(), :item_validate)
      Process.get(:item_validate_result, :ok)
    end

    @impl true
    def skilluse_check(_game_state, _target, _level, _definition) do
      send(self(), :item_skilluse_check)
      Process.get(:item_skilluse_check_result, :ok)
    end

    @impl true
    def after_range_check(_game_state, _target, _level, _definition) do
      send(self(), :item_after_range_check)
      Process.get(:item_after_range_check_result, :ok)
    end

    @impl true
    def begin_attempt(game_state, _target, _level, _definition) do
      send(self(), :item_begin_attempt)

      case Process.get(:item_begin_attempt_result, :ok) do
        :ok -> {:ok, game_state}
        error -> error
      end
    end
  end

  defp game_state(sp, learned) do
    %PlayerState{
      character_id: 1000,
      x: 10,
      y: 10,
      map_name: "prontera",
      action_state: :idle,
      movement_state: :standing,
      skill_cooldowns: %{},
      act_delay_until: 0,
      stats: %PlayerStats{
        base_stats: %BaseStats{str: 1, agi: 1, vit: 1, int: 1, dex: 1, luk: 1},
        current_state: %CurrentState{sp: sp, hp: 100},
        derived_stats: %DerivedStats{max_sp: 200, max_hp: 100},
        progression: %PlayerProgression{learned_skills: learned},
        equipment: %Equipment{}
      }
    }
  end

  defp no_cast_skill(gs) do
    stub(Catalog, :by_id, fn 29 ->
      {:ok,
       %Definition{
         id: 29,
         name: :cost_skill,
         display_name: "Cost Skill",
         max_level: 1,
         target_type: :self,
         sp_cost: [0],
         cast_time: [1_000],
         fixed_cast_time: [400]
       }}
    end)

    stub(Catalog, :active_module_for, fn :cost_skill -> {:ok, DynamicCastTimeSkill} end)
    stub(UnitRegistry, :get_unit_info, fn :player, 1000 -> {:ok, %{stats: gs.stats}} end)
    gs
  end

  defp cast_ready_state(sp, learned) do
    gs = game_state(sp, learned)
    put_in(gs.stats.progression, %{gs.stats.progression | job_id: 0, job_level: 1, base_level: 1})
  end

  defp game_state(sp, learned, equipment) do
    gs = game_state(sp, learned)
    %{gs | stats: %{gs.stats | modifiers: %Modifiers{equipment: equipment}}}
  end

  defp stub_provoke_target(target_id) do
    stub(TargetResolver, :resolve, fn ^target_id ->
      {:ok, self(), struct(MobState, instance_id: target_id, hp: 1), :mob}
    end)
  end

  defp register_player(id, attrs \\ %{}) do
    state =
      Map.merge(
        %PlayerState{
          character_id: id,
          map_name: "prontera",
          x: 14,
          y: 10,
          party_id: 0,
          guild_id: 0,
          action_state: :idle,
          stats: %{current_state: %{hp: 100}}
        },
        attrs
      )

    :ok = UnitRegistry.register_unit(:player, id, PlayerState, state, self())
    :ok = SpatialIndex.add_unit(:player, id, 14, 10, "prontera")
    state
  end

  defp resurrection_game_state do
    %{
      game_state(100, %{54 => 1})
      | inventory: %{0 => %InventoryItem{nameid: 717, amount: 1, equip: 0}},
        pending_inventory_persist: []
    }
  end

  defp resurrection_mob do
    %MobState{
      instance_id: 2_000,
      mob_id: 1,
      mob_data: Aesir.TestMob.definition(),
      spawn_ref: nil,
      x: 14,
      y: 10,
      map_name: "prontera",
      hp: 100,
      sp: 0,
      spawned_at: 0
    }
    |> Aesir.TestMob.publish(max_hp: 100, max_sp: 0)
  end

  defp enemy_definition(range) do
    %Definition{
      id: 6,
      name: :sm_provoke,
      display_name: "Provoke",
      max_level: 10,
      target_type: :target_enemy,
      damage_type: :no_damage,
      range: range,
      sp_cost: List.duplicate(9, 10)
    }
  end

  describe "aggregate-local effects" do
    defp local_effects_skill(target_type) do
      definition = %Definition{
        id: 29,
        name: :local_effects,
        display_name: "Local Effects",
        max_level: 1,
        target_type: target_type,
        range: 9,
        sp_cost: [0]
      }

      stub(Catalog, :by_id, fn 29 -> {:ok, definition} end)
      stub(Catalog, :active_module_for, fn :local_effects -> {:ok, LocalEffectsSkill} end)
    end

    test "a ground cast that settles local effects announces its cell" do
      local_effects_skill(:ground)

      expect(Broadcast, :to_in_range, fn "prontera", 12, 10, _range, packet ->
        assert %Aesir.Net.GroundSkill{skill_id: 29, src_id: 1000, x: 12, y: 10} = packet
        :ok
      end)

      assert {:local_effects, _caster, []} =
               Interpreter.cast(game_state(100, %{29 => 1}), 29, 1, {:ground, 12, 10})
    end

    test "a ground effect that fails after showing itself spends its cost and announces its cell" do
      definition = %Definition{
        id: 29,
        name: :after_effect,
        display_name: "After Effect",
        max_level: 1,
        target_type: :ground,
        range: 9,
        sp_cost: [10],
        item_cost: [%{id: 717, amount: 1}]
      }

      stub(Catalog, :by_id, fn 29 -> {:ok, definition} end)
      stub(Catalog, :active_module_for, fn :after_effect -> {:ok, AfterEffectSkill} end)

      caster = %{
        game_state(100, %{29 => 1})
        | inventory: %{0 => %InventoryItem{nameid: 717, amount: 2, equip: 0}},
          pending_inventory_persist: []
      }

      expect(Broadcast, :to_in_range, fn "prontera", 12, 10, _range, packet ->
        assert %Aesir.Net.GroundSkill{skill_id: 29, x: 12, y: 10} = packet
        :ok
      end)

      assert {:failed, failed, :skill_failed, :after_effect} =
               Interpreter.cast(caster, 29, 1, {:ground, 12, 10})

      assert failed.stats.current_state.sp == 90
      assert failed.inventory[0].amount == 1
    end

    test "a self cast that settles local effects announces no cell" do
      local_effects_skill(:self)
      reject(&Broadcast.to_in_range/5)

      assert {:local_effects, _caster, []} =
               Interpreter.cast(game_state(100, %{29 => 1}), 29, 1, :self)
    end
  end

  describe "cast origins" do
    setup do
      definition = %Definition{
        id: 29,
        name: :origin_aware,
        display_name: "Origin Aware",
        max_level: 1,
        target_type: :self,
        sp_cost: [0]
      }

      homunculus_definition = %{definition | id: 8_001, cast_time: [100]}

      stub(Catalog, :by_id, fn
        29 -> {:ok, definition}
        8_001 -> {:ok, homunculus_definition}
      end)

      stub(Catalog, :active_module_for, fn :origin_aware -> {:ok, OriginAwareSkill} end)
      :ok
    end

    test "normal casts expose the player skill origin only during the callback" do
      assert {:ok, _} = Interpreter.cast(game_state(100, %{29 => 1}), 29, 1, :self)
      assert_received {:cast_origin, :normal}

      assert_received {:skill_origin,
                       %{
                         skill: :origin_aware,
                         caster: {:player, 1000},
                         invocation: :normal,
                         autocast_flag?: false
                       }}

      assert Origin.current() == nil
    end

    test "timed Homunculus casts keep the shared begin shape and dispatch their origin" do
      caster =
        build(:homunculus_state,
          id: 1,
          owner_character_id: 100,
          owner_session_pid: self(),
          class_id: 6_001,
          name: "Lif",
          lifecycle: :active,
          hp: 100,
          sp: 100,
          learned_skills: %{8_001 => 1},
          world_gid: 1_500_001,
          map_name: "prontera",
          x: 10,
          y: 10
        )

      assert {:casting, ^caster, %{skill_id: 8_001}} =
               Interpreter.begin_cast(caster, 8_001, 1, :self)

      assert {:ok, _updated} =
               Interpreter.complete_cast(%{caster | action_state: :casting}, 8_001, 1, :self)

      assert_received {:cast_origin, :homunculus}
    end

    test "item casts dispatch item origin" do
      assert {:ok, _} = Interpreter.item_cast(game_state(100, %{}), 29, 1, :self)
      assert_received {:cast_origin, :item}
      assert_received {:skill_origin, %{invocation: :item, autocast_flag?: false}}
    end

    test "auto casts dispatch auto origin" do
      assert {:ok, _} = Interpreter.auto_cast(game_state(100, %{}), 29, 1, :self)
      assert_received {:cast_origin, :auto}
    end

    test "a status auto cast is an unflagged auto invocation" do
      assert {:ok, _} = Interpreter.auto_cast(game_state(100, %{}), 29, 1, :self)

      assert_received {:skill_origin,
                       %{caster: {:player, 1000}, invocation: :auto, autocast_flag?: false}}

      refute Origin.autocast?({:player, 1000})
    end

    test "an equipment proc cast sets the wearer's autocast flag only while it runs" do
      assert {:ok, _} = Interpreter.proc_cast(game_state(100, %{}), 29, 1, :self)
      assert_received {:cast_origin, :auto}

      assert_received {:skill_origin,
                       %{caster: {:player, 1000}, invocation: :auto, autocast_flag?: true}}

      refute Origin.autocast?({:player, 1000})
      assert Origin.current() == nil
    end

    test "a status auto cast inside a flagged invocation keeps the enclosing flag" do
      Origin.with_skill(
        :sm_bash,
        {:player, 1000},
        %{invocation: :auto, autocast_flag?: true},
        fn ->
          assert {:ok, _} = Interpreter.auto_cast(game_state(100, %{}), 29, 1, :self)
          assert_received {:skill_origin, %{invocation: :auto, autocast_flag?: true}}
          assert Origin.autocast?({:player, 1000})
        end
      )
    end

    test "an equipment proc inside a flagged invocation resets the flag on return" do
      Origin.with_skill(
        :sm_bash,
        {:player, 1000},
        %{invocation: :auto, autocast_flag?: true},
        fn ->
          assert {:ok, _} = Interpreter.proc_cast(game_state(100, %{}), 29, 1, :self)
          refute Origin.autocast?({:player, 1000})
        end
      )
    end
  end

  test "unknown skill returns :unknown_skill" do
    assert {:error, :unknown_skill} =
             Interpreter.cast(game_state(100, %{29 => 1}), 999_999, 1, :self)
  end

  test "skill not learned returns :skill_not_learned" do
    assert {:error, :skill_not_learned} =
             Interpreter.cast(game_state(100, %{}), 29, 1, :self)
  end

  test "a copied skill casts at its recorded level" do
    definition = %Definition{
      id: 6,
      name: :sm_provoke,
      display_name: "Copied Skill",
      max_level: 2,
      target_type: :self,
      sp_cost: [0, 0],
      cast_time: [0, 0]
    }

    stub(Catalog, :by_id, fn 6 -> {:ok, definition} end)

    stub(SmProvoke, :cast, fn caster, :self, level, _definition ->
      send(self(), {:copied_skill_cast, level})
      {:ok, caster}
    end)

    state = %{game_state(100, %{}) | plagiarized: %{skill_id: 6, level: 2}}

    assert {:ok, _updated} = Interpreter.cast(state, 6, 2, :self)
    assert_received {:copied_skill_cast, 2}
  end

  test "casting above learned level returns :skill_not_learned" do
    assert {:error, :skill_not_learned} =
             Interpreter.cast(game_state(100, %{29 => 1}), 29, 5, :self)
  end

  test "a retained quest skill casts only on its owner lineage" do
    definition =
      Definition.build!(
        [
          id: 29,
          name: :origin_aware,
          display_name: "Fixture Archer Quest",
          max_level: 1,
          target_type: :self,
          sp_cost: [0],
          quest_skill: true,
          quest_owner_job: :archer
        ],
        __MODULE__
      )

    stub(Catalog, :by_id, fn 29 -> {:ok, definition} end)
    stub(Catalog, :active_module_for, fn :origin_aware -> {:ok, OriginAwareSkill} end)

    off_lineage =
      put_in(
        game_state(100, %{29 => 1}),
        [Access.key!(:stats), Access.key!(:progression), Access.key!(:job_id)],
        1
      )

    eligible =
      put_in(
        game_state(100, %{29 => 1}),
        [Access.key!(:stats), Access.key!(:progression), Access.key!(:job_id)],
        11
      )

    assert {:error, :skill_not_learned} = Interpreter.cast(off_lineage, 29, 1, :self)
    assert {:ok, _updated} = Interpreter.cast(eligible, 29, 1, :self)
  end

  test "insufficient SP returns :insufficient_sp and does not apply the effect" do
    reject(&StatusInterpreter.apply_status/4)

    assert {:error, :insufficient_sp} =
             Interpreter.cast(game_state(1, %{29 => 1}), 29, 1, :self)
  end

  describe "input-aware casts" do
    setup do
      definition = %Definition{
        id: 29,
        name: :input_aware,
        display_name: "Input Aware",
        max_level: 1,
        target_type: :self,
        sp_cost: [10],
        cooldown: [10_000]
      }

      stub(Catalog, :by_id, fn 29 -> {:ok, definition} end)
      stub(Catalog, :active_module_for, fn :input_aware -> {:ok, InputAwareSkill} end)
      :ok
    end

    test "preflight validates without mutating resources or running the callback" do
      initial = game_state(50, %{29 => 1})

      assert :ok = Interpreter.preflight_cast(initial, 29, 1, :self)
      assert initial.stats.current_state.sp == 50
      assert initial.skill_cooldowns == %{}
      refute_received {:input_cast, _input}
      refute_received :ordinary_input_fallback
    end

    test "preflight leaves the items to the input completion's cast end" do
      definition = %Definition{
        id: 29,
        name: :input_aware,
        display_name: "Input Aware",
        max_level: 1,
        target_type: :self,
        sp_cost: [10],
        item_cost: [%{id: 717, amount: 1}]
      }

      stub(Catalog, :by_id, fn 29 -> {:ok, definition} end)
      initial = Map.merge(game_state(50, %{29 => 1}), %{inventory: %{}})

      assert :ok = Interpreter.preflight_cast(initial, 29, 1, :self)

      assert {:error, :missing_catalyst} =
               Interpreter.complete_cast_with_input(initial, 29, 1, :self, "hello")

      refute_received {:input_cast, _input}
    end

    test "completion invokes the input callback and uses ordinary commitment" do
      assert {:ok, updated} =
               Interpreter.complete_cast_with_input(
                 game_state(50, %{29 => 1}),
                 29,
                 1,
                 :self,
                 "hello"
               )

      assert_received {:input_cast, "hello"}
      assert updated.stats.current_state.sp == 40
      assert Map.has_key?(updated.skill_cooldowns, 29)
    end

    test "a completion that passes its checks ends the caster's attack" do
      attacking = %{
        game_state(50, %{29 => 1})
        | action_state: :attacking,
          combat_target_id: 2_000
      }

      assert {:ok, updated} =
               Interpreter.complete_cast_with_input(attacking, 29, 1, :self, "hello")

      assert updated.action_state == :idle
      assert updated.combat_target_id == nil
    end

    test "completion fully revalidates and commits nothing after cooldown lands" do
      initial = game_state(50, %{29 => 1})
      assert :ok = Interpreter.preflight_cast(initial, 29, 1, :self)

      blocked = %{
        initial
        | skill_cooldowns: %{29 => System.monotonic_time(:millisecond) + 10_000}
      }

      assert {:error, {:not_ok, :silent}} =
               Interpreter.complete_cast_with_input(blocked, 29, 1, :self, "hello")

      assert blocked.stats.current_state.sp == 50
      refute_received {:input_cast, _input}
    end

    test "skills without the input callback fall back to their ordinary callback" do
      stub(Catalog, :active_module_for, fn :input_aware -> {:ok, OriginAwareSkill} end)

      assert {:ok, _updated} =
               Interpreter.complete_cast_with_input(
                 game_state(50, %{29 => 1}),
                 29,
                 1,
                 :self,
                 "ignored"
               )

      assert_received {:cast_origin, :normal}
    end
  end

  test "targeting another unit on a self-only skill returns :invalid_target" do
    stub(Catalog, :by_id, fn 29 ->
      {:ok,
       %Definition{
         id: 29,
         name: :al_incagi,
         display_name: "Self Test",
         max_level: 10,
         target_type: :self,
         range: 9,
         sp_cost: List.duplicate(9, 10)
       }}
    end)

    :ok = SpatialIndex.add_unit(:player, 2000, 11, 10, "prontera")

    assert {:error, :invalid_target} =
             Interpreter.cast(game_state(100, %{29 => 1}), 29, 1, {:unit, 2000})
  end

  test "ordinary enemy skills pay for a corpse target and end without their effect" do
    :ok = MapFlags.set_runtime("prontera", :pvp, true)
    on_exit(fn -> :ok = MapFlags.clear_runtime("prontera", :pvp) end)

    register_player(7001, %{action_state: :dead, stats: %{current_state: %{hp: 0}}})
    stub(Catalog, :by_id, fn 6 -> {:ok, enemy_definition(9)} end)

    assert {:skipped, caster, :target_dead} =
             Interpreter.cast(game_state(100, %{6 => 1}), 6, 1, {:unit, 7001})

    assert caster.stats.current_state.sp == 91
  end

  test "ordinary ally and target-any skills pay for a corpse and end without their effect" do
    corpse = %PlayerState{action_state: :dead, stats: %{current_state: %{hp: 0}}}

    Mimic.copy(TargetResolver)
    stub(TargetResolver, :resolve, fn 2_000 -> {:ok, self(), corpse, :player} end)
    stub(Combat, :resolve_target_position, fn 2_000 -> {:ok, :player, {14, 10, "prontera"}} end)

    for target_type <- [:target_ally, :target_any] do
      stub(Catalog, :by_id, fn 29 ->
        {:ok, %{definition_with_cooldown([]) | target_type: target_type}}
      end)

      assert {:skipped, caster, :target_dead} =
               Interpreter.cast(game_state(100, %{29 => 1}), 29, 1, {:unit, 2_000})

      assert caster.stats.current_state.sp < 100
    end
  end

  describe "paid refusals the reference keeps" do
    setup do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)
      on_exit(fn -> :ok = MapFlags.clear_runtime("prontera", :pvp) end)
      register_player(7001)
      :ok
    end

    test "an Emperium refusal keeps the type-1 requirement and nothing else" do
      stub(Catalog, :by_id, fn 6 ->
        {:ok, %{enemy_definition(9) | cooldown: [10_000], after_cast_delay: [1_000]}}
      end)

      stub(SmProvoke, :cast, fn _caster, _target, _level, _definition ->
        {:error, :skill_not_allowed}
      end)

      gs = game_state(100, %{6 => 1})

      assert {:failed, caster, :skill_not_allowed, :type1_only} =
               Interpreter.cast(gs, 6, 1, {:unit, 7001})

      assert caster.stats.current_state.sp == 91
      assert caster.skill_cooldowns == %{}
      assert caster.act_delay_until == gs.act_delay_until
    end

    # A wall already in the way stops the cast before it starts; one that rises
    # during a timed cast fails its end after the requirement.
    test "a walk path blocked during the cast keeps the requirement and its items, without pacing" do
      Mimic.copy(Cell)
      stub(Cell, :blocks_projectiles?, fn "prontera", _x, _y -> false end)

      stub(Catalog, :by_id, fn 6 ->
        {:ok,
         %{
           enemy_definition(9)
           | damage_type: nil,
             cast_time: [1_000],
             cooldown: [10_000],
             after_cast_delay: [1_000],
             item_cost: [%{id: 717, amount: 1}]
         }}
      end)

      gs = %{
        game_state(100, %{6 => 1})
        | inventory: %{0 => %InventoryItem{nameid: 717, amount: 2, equip: 0}}
      }

      assert {:casting, casting, _info} = Interpreter.begin_cast(gs, 6, 1, {:unit, 7001})
      stub(Cell, :blocks_projectiles?, fn "prontera", x, y -> {x, y} == {12, 10} end)

      assert {:failed, caster, :projectile_blocked, :requirements_only} =
               Interpreter.complete_cast(casting, 6, 1, {:unit, 7001})

      assert caster.stats.current_state.sp == 91
      assert Inventory.held_amount(caster.inventory, 717) == 1
      assert caster.skill_cooldowns == %{}
      assert caster.act_delay_until == gs.act_delay_until
    end
  end

  describe "the combo window a skill attack ends" do
    setup do
      stub(Catalog, :by_id, fn 6 ->
        {:ok, %{enemy_definition(9) | sp_cost: List.duplicate(0, 10)}}
      end)

      stub_provoke_target(2_000)

      stub(SpatialIndex, :get_unit_position, fn
        :player, 2_000 -> {:error, :not_found}
        :mob, 2_000 -> {:ok, {14, 10, "prontera"}}
      end)

      :ok
    end

    test "a skill effect that executed an attack ends the open window" do
      stub(SmProvoke, :cast, fn caster, {:unit, 2_000}, 1, _definition ->
        Origin.mark_skill_attack()
        {:ok, caster}
      end)

      combo = Combo.open(Combo.new(), :quadruple, 9_999_999_999)
      gs = %{game_state(100, %{6 => 1}) | combo: combo}

      assert {:ok, caster} = Interpreter.cast(gs, 6, 1, {:unit, 2_000})
      assert caster.combo.stage == :idle
      assert caster.combo.generation > combo.generation
    end

    test "a skill effect that executed no attack keeps the open window" do
      stub(SmProvoke, :cast, fn caster, {:unit, 2_000}, 1, _definition -> {:ok, caster} end)

      combo = Combo.open(Combo.new(), :quadruple, 9_999_999_999)
      gs = %{game_state(100, %{6 => 1}) | combo: combo}

      assert {:ok, caster} = Interpreter.cast(gs, 6, 1, {:unit, 2_000})
      assert caster.combo == combo
    end

    test "an auto cast that executed an attack ends the open window" do
      definition = %{enemy_definition(9) | sp_cost: List.duplicate(0, 10)}
      stub(Catalog, :by_id, fn 6 -> {:ok, definition} end)
      stub(Catalog, :active_module_for, fn :sm_provoke -> {:ok, OriginAwareAttackSkill} end)

      combo = Combo.open(Combo.new(), :quadruple, 9_999_999_999)
      gs = %{game_state(100, %{6 => 1}) | combo: combo}

      assert {:ok, caster} = Interpreter.auto_cast(gs, 6, 1, :self)
      assert caster.combo.stage == :idle
    end

    test "an item cast that executed no attack keeps the open window" do
      definition = %{enemy_definition(9) | sp_cost: List.duplicate(0, 10)}
      stub(Catalog, :by_id, fn 6 -> {:ok, definition} end)
      stub(Catalog, :active_module_for, fn :sm_provoke -> {:ok, OriginAwareSkill} end)

      combo = Combo.open(Combo.new(), :quadruple, 9_999_999_999)
      gs = %{game_state(100, %{6 => 1}) | combo: combo}

      assert {:ok, caster} = Interpreter.item_cast(gs, 6, 1, {:unit, 2_000})
      assert caster.combo == combo
    end

    test "an attack executed outside the invocation never ends the window" do
      stub(SmProvoke, :cast, fn caster, {:unit, 2_000}, 1, _definition -> {:ok, caster} end)
      Origin.mark_skill_attack()

      combo = Combo.open(Combo.new(), :quadruple, 9_999_999_999)
      gs = %{game_state(100, %{6 => 1}) | combo: combo}

      assert {:ok, caster} = Interpreter.cast(gs, 6, 1, {:unit, 2_000})
      assert caster.combo == combo
    end
  end

  test "a corpse-target skill accepts a nearby corpse" do
    corpse = %PlayerState{action_state: :dead, stats: %{current_state: %{hp: 0}}}

    Mimic.copy(TargetResolver)
    stub(TargetResolver, :resolve, fn 2_000 -> {:ok, self(), corpse, :player} end)
    stub(Combat, :resolve_target_position, fn 2_000 -> {:ok, :player, {14, 10, "prontera"}} end)
    stub(Catalog, :by_id, fn 6 -> {:ok, unit_definition(:target_corpse, 5)} end)
    stub(SmProvoke, :cast, fn caster, {:unit, 2_000}, 1, _definition -> {:ok, caster} end)

    assert {:ok, _} = Interpreter.cast(game_state(100, %{6 => 1}), 6, 1, {:unit, 2_000})
  end

  test "a resurrection-target skill accepts a nearby player corpse" do
    corpse = %PlayerState{action_state: :dead, stats: %{current_state: %{hp: 0}}}

    Mimic.copy(TargetResolver)
    stub(TargetResolver, :resolve, fn 2_000 -> {:ok, self(), corpse, :player} end)
    stub(Combat, :resolve_target_position, fn 2_000 -> {:ok, :player, {14, 10, "prontera"}} end)
    stub(Catalog, :by_id, fn 6 -> {:ok, unit_definition(:target_resurrection, 5)} end)
    stub(SmProvoke, :cast, fn caster, {:unit, 2_000}, 1, _definition -> {:ok, caster} end)

    assert {:ok, _} = Interpreter.cast(game_state(100, %{6 => 1}), 6, 1, {:unit, 2_000})
  end

  test "a corpse-target skill rejects a living target" do
    living = %PlayerState{action_state: :idle, stats: %{current_state: %{hp: 100}}}

    Mimic.copy(TargetResolver)
    stub(TargetResolver, :resolve, fn 2_000 -> {:ok, self(), living, :player} end)
    stub(Catalog, :by_id, fn 6 -> {:ok, unit_definition(:target_corpse, 5)} end)
    :ok = SpatialIndex.add_unit(:player, 2_000, 11, 10, "prontera")

    assert {:error, :invalid_target} =
             Interpreter.cast(game_state(100, %{6 => 1}), 6, 1, {:unit, 2_000})
  end

  test "a corpse-target skill returns a typed error when the target session exits during resolution" do
    Mimic.copy(TargetResolver)
    stub(TargetResolver, :resolve, fn 2_000 -> exit(:shutdown) end)
    stub(Catalog, :by_id, fn 6 -> {:ok, unit_definition(:target_corpse, 5)} end)

    assert {:error, :target_not_found} =
             Interpreter.cast(game_state(100, %{6 => 1}), 6, 1, {:unit, 2_000})
  end

  test "a corpse-target skill rejects an out-of-range corpse" do
    corpse = %PlayerState{action_state: :dead, stats: %{current_state: %{hp: 0}}}

    Mimic.copy(TargetResolver)
    stub(TargetResolver, :resolve, fn 2_000 -> {:ok, self(), corpse, :player} end)
    stub(Combat, :resolve_target_position, fn 2_000 -> {:ok, :player, {20, 10, "prontera"}} end)
    stub(Catalog, :by_id, fn 6 -> {:ok, unit_definition(:target_corpse, 5)} end)

    assert {:error, :out_of_range} =
             Interpreter.cast(game_state(100, %{6 => 1}), 6, 1, {:unit, 2_000})
  end

  test "happy path applies the effect and deducts SP" do
    stub(StatusInterpreter, :apply_status, fn :player, 1000, :sc_increaseagi, _params -> :ok end)

    gs = game_state(100, %{29 => 1})
    assert {:ok, updated} = Interpreter.cast(gs, 29, 1, :self)
    assert updated.stats.current_state.sp == 100 - 18
  end

  test "an all-SP cost resolves against the whole pool, which the effect sees paid" do
    definition = %Definition{
      id: 29,
      name: :cost_skill,
      display_name: "Cost Skill",
      max_level: 1,
      target_type: :self,
      sp_cost: [:all]
    }

    stub(Catalog, :by_id, fn 29 -> {:ok, definition} end)
    stub(Catalog, :active_module_for, fn :cost_skill -> {:ok, StaticCostSkill} end)

    assert {:ok, updated} = Interpreter.cast(game_state(50, %{29 => 1}), 29, 1, :self)
    assert_received {:cost_skill_sp, 0}
    assert updated.stats.current_state.sp == 0
  end

  test "resolves an instant dynamic cost at its cast begin and again at its cast end" do
    definition = %Definition{
      id: 29,
      name: :cost_skill,
      display_name: "Cost Skill",
      max_level: 1,
      target_type: :self
    }

    stub(Catalog, :by_id, fn 29 -> {:ok, definition} end)
    stub(Catalog, :active_module_for, fn :cost_skill -> {:ok, DynamicCostSkill} end)

    Process.put(:interpreter_test_dynamic_sp, 10)
    gs = game_state(50, %{29 => 1})
    assert {:ok, updated} = Interpreter.cast(gs, 29, 1, :self)

    assert_received {:dynamic_cost_prepared, 10}
    assert_received {:dynamic_cost_prepared, 10}
    refute_received {:dynamic_cost_prepared, 10}
    assert updated.stats.current_state.sp == 40
  end

  test "re-runs a dynamic cost at completion before applying its effect" do
    definition = %Definition{
      id: 29,
      name: :cost_skill,
      display_name: "Cost Skill",
      max_level: 1,
      target_type: :self,
      cast_time: [1_000]
    }

    stub(Catalog, :by_id, fn 29 -> {:ok, definition} end)
    stub(Catalog, :active_module_for, fn :cost_skill -> {:ok, DynamicCostSkill} end)

    Process.put(:interpreter_test_dynamic_sp, 10)
    started = game_state(50, %{29 => 1})
    assert {:casting, ^started, _info} = Interpreter.begin_cast(started, 29, 1, :self)
    assert_received {:dynamic_cost_prepared, 10}

    Process.put(:interpreter_test_dynamic_sp, 60)

    assert {:ok, updated} = Interpreter.complete_cast(started, 29, 1, :self)

    assert_received {:dynamic_cost_prepared, 60}
    refute_received {:dynamic_cost_prepared, 60}
    assert_received {:cost_skill_sp, 0}
    assert updated.stats.current_state.sp == 0
  end

  test "a completion short of SP spends what the caster holds" do
    definition = %Definition{
      id: 29,
      name: :cost_skill,
      display_name: "Cost Skill",
      max_level: 1,
      target_type: :self,
      sp_cost: [10],
      cast_time: [1_000]
    }

    stub(Catalog, :by_id, fn 29 -> {:ok, definition} end)
    stub(Catalog, :active_module_for, fn :cost_skill -> {:ok, StaticCostSkill} end)

    started = game_state(50, %{29 => 1})
    assert {:casting, ^started, _info} = Interpreter.begin_cast(started, 29, 1, :self)

    depleted = put_in(started.stats.current_state.sp, 5)
    assert {:ok, updated} = Interpreter.complete_cast(depleted, 29, 1, :self)
    assert_received {:cost_skill_sp, 0}
    assert updated.stats.current_state.sp == 0
  end

  test "rejects a dynamic cost with nil SP before the effect runs" do
    definition = %Definition{
      id: 29,
      name: :cost_skill,
      display_name: "Cost Skill",
      max_level: 1,
      target_type: :self
    }

    stub(Catalog, :by_id, fn 29 -> {:ok, definition} end)
    stub(Catalog, :active_module_for, fn :cost_skill -> {:ok, DynamicCostSkill} end)

    Process.put(:interpreter_test_dynamic_sp, nil)

    assert {:error, :invalid_cost} =
             Interpreter.cast(game_state(50, %{29 => 1}), 29, 1, :self)

    assert_received {:dynamic_cost_prepared, nil}
    refute_received {:cost_skill_sp, _}
  end

  test "rejects invalid dynamic costs before the effect runs" do
    definition = %Definition{
      id: 29,
      name: :cost_skill,
      display_name: "Cost Skill",
      max_level: 1,
      target_type: :self
    }

    stub(Catalog, :by_id, fn 29 -> {:ok, definition} end)
    stub(Catalog, :active_module_for, fn :cost_skill -> {:ok, MalformedCostSkill} end)

    for dynamic_cost <- [nil, %{}, %Cost{hp: -1}, %Cost{sp: :all}, %Cost{spheres: -1}] do
      Process.put(:interpreter_test_dynamic_cost, dynamic_cost)

      assert {:error, :invalid_cost} = Interpreter.cast(game_state(50, %{29 => 1}), 29, 1, :self)
      refute_received :malformed_cost_effect
    end
  end

  test "applies a prepared sphere cost after an effect changes the returned state" do
    definition = %Definition{
      id: 29,
      name: :cost_skill,
      display_name: "Cost Skill",
      max_level: 1,
      target_type: :self,
      sp_cost: [0],
      sphere_cost: [1]
    }

    stub(Catalog, :by_id, fn 29 -> {:ok, definition} end)
    stub(Catalog, :active_module_for, fn :cost_skill -> {:ok, ResourceChangingCostSkill} end)

    {spheres, _entry} = SpiritSpheres.summon(SpiritSpheres.new(), 60_000, 5)
    game_state = Map.put(game_state(50, %{29 => 1}), :spirit_spheres, spheres)

    assert {:ok, updated} = Interpreter.cast(game_state, 29, 1, :self)
    assert_received :resource_changing_effect
    assert SpiritSpheres.count(updated.spirit_spheres) == 0
  end

  test "re-validates active requirements at completion before the effect runs" do
    definition = %Definition{
      id: 29,
      name: :cost_skill,
      display_name: "Cost Skill",
      max_level: 1,
      target_type: :self,
      sp_cost: [0],
      cast_time: [1_000]
    }

    stub(Catalog, :by_id, fn 29 -> {:ok, definition} end)
    stub(Catalog, :active_module_for, fn :cost_skill -> {:ok, CompletionValidationSkill} end)

    Process.put(:interpreter_test_allow_cast?, true)
    starting = game_state(50, %{29 => 1})
    assert {:casting, ^starting, _info} = Interpreter.begin_cast(starting, 29, 1, :self)

    Process.put(:interpreter_test_allow_cast?, false)

    assert {:error, :requirements_changed} =
             Interpreter.complete_cast(starting, 29, 1, :self)

    refute_received :completion_validation_effect
  end

  test "commits fixed HP, SP, and sphere costs before the effect" do
    definition = %Definition{
      id: 29,
      name: :cost_skill,
      display_name: "Cost Skill",
      max_level: 1,
      target_type: :self,
      hp_cost: [10],
      sp_cost: [20],
      sphere_cost: [2]
    }

    stub(Catalog, :by_id, fn 29 -> {:ok, definition} end)
    stub(Catalog, :active_module_for, fn :cost_skill -> {:ok, StaticCostSkill} end)

    spheres =
      Enum.reduce(1..2, SpiritSpheres.new(), fn _, acc ->
        {next, _entry} = SpiritSpheres.summon(acc, 60_000, 5)
        next
      end)

    game_state = Map.put(game_state(50, %{29 => 1}), :spirit_spheres, spheres)

    assert {:ok, updated} = Interpreter.cast(game_state, 29, 1, :self)
    assert_received {:cost_skill_sp, 30}
    assert updated.stats.current_state.hp == 90
    assert updated.stats.current_state.sp == 30
    assert SpiritSpheres.count(updated.spirit_spheres) == 0
  end

  test "a deferred descriptor carries what is left after the paid primary cost, without delay" do
    definition = %Definition{
      id: 29,
      name: :cost_skill,
      display_name: "Cost Skill",
      max_level: 1,
      target_type: :self,
      hp_cost: [10],
      sp_cost: [20],
      after_cast_delay: [1_000],
      cooldown: [1_000]
    }

    stub(Catalog, :by_id, fn 29 -> {:ok, definition} end)
    stub(Catalog, :active_module_for, fn :cost_skill -> {:ok, DeferredCostSkill} end)

    game_state = game_state(50, %{29 => 1})

    assert {:deferred, paid,
            %Interpreter.Deferred{
              effect: :spirit_action,
              cost: %Cost{hp: 0, sp: 0},
              skill_id: 29,
              level: 1,
              target: :self
            } = deferred} = Interpreter.cast(game_state, 29, 1, :self)

    assert paid.stats.current_state.hp == 90
    assert paid.stats.current_state.sp == 30
    assert paid.act_delay_until == 0

    assert {:ok, settled} = Interpreter.settle_deferred(paid, deferred)
    assert settled.stats.current_state.hp == 90
    assert settled.stats.current_state.sp == 30
    assert settled.skill_cooldowns[29] > System.monotonic_time(:millisecond)
    assert settled.act_delay_until > System.monotonic_time(:millisecond)
  end

  defp definition_with_cooldown(cooldown) do
    %Definition{
      id: 29,
      name: :al_incagi,
      display_name: "Increase AGI",
      max_level: 10,
      target_type: :target_ally,
      range: 9,
      sp_cost: [18, 21, 24, 27, 30, 33, 36, 39, 42, 45],
      cooldown: cooldown
    }
  end

  test "second cast within the cooldown window is refused, silently without delay notices" do
    stub(StatusInterpreter, :apply_status, fn :player, 1000, :sc_increaseagi, _params -> :ok end)
    stub(Catalog, :by_id, fn 29 -> {:ok, definition_with_cooldown([10_000])} end)

    gs = game_state(100, %{29 => 1})

    assert {:ok, updated} = Interpreter.cast(gs, 29, 1, :self)
    assert {:error, {:not_ok, :silent}} = Interpreter.cast(updated, 29, 1, :self)
  end

  test "casting a passive skill returns :passive_skill" do
    stub(Catalog, :by_id, fn 2 ->
      {:ok,
       %Definition{
         id: 2,
         name: :sm_sword,
         display_name: "Sword Mastery",
         max_level: 10,
         target_type: :passive
       }}
    end)

    assert {:error, :passive_skill} =
             Interpreter.cast(game_state(100, %{2 => 5}), 2, 5, :self)
  end

  test "zero-duration cooldown casts repeatedly and writes no entry" do
    stub(StatusInterpreter, :apply_status, fn :player, 1000, :sc_increaseagi, _params -> :ok end)
    stub(Catalog, :by_id, fn 29 -> {:ok, definition_with_cooldown([])} end)

    gs = game_state(100, %{29 => 1})

    assert {:ok, updated} = Interpreter.cast(gs, 29, 1, :self)
    assert updated.skill_cooldowns == %{}
    assert {:ok, _} = Interpreter.cast(updated, 29, 1, :self)
  end

  test "targeted skill cast beyond definition.range returns :out_of_range" do
    stub(Catalog, :by_id, fn 6 -> {:ok, enemy_definition(5)} end)

    stub(SpatialIndex, :get_unit_position, fn
      :player, 9999 -> {:error, :not_found}
      :mob, 9999 -> {:ok, {20, 20, "prontera"}}
    end)

    gs = game_state(100, %{6 => 1})
    assert {:error, :out_of_range} = Interpreter.cast(gs, 6, 1, {:unit, 9999})
  end

  test "targeted skill cast within definition.range proceeds to behavior" do
    stub(Catalog, :by_id, fn 6 -> {:ok, enemy_definition(5)} end)
    stub_provoke_target(9999)

    stub(SpatialIndex, :get_unit_position, fn
      :player, 9999 -> {:error, :not_found}
      :mob, 9999 -> {:ok, {14, 10, "prontera"}}
    end)

    stub(StatusInterpreter, :apply_status, fn _type, _id, _status, _params -> :ok end)

    gs = game_state(100, %{6 => 1})
    assert {:ok, _} = Interpreter.cast(gs, 6, 1, {:unit, 9999})
  end

  describe "target concealment" do
    setup do
      stub_provoke_target(9999)

      stub(SpatialIndex, :get_unit_position, fn
        :player, 9999 -> {:error, :not_found}
        :mob, 9999 -> {:ok, {14, 10, "prontera"}}
      end)

      stub(StatusInterpreter, :apply_status, fn _type, _id, _status, _params -> :ok end)
      :ok
    end

    test "Cloaking fails the cast begin before any SP is spent" do
      stub(Catalog, :by_id, fn 6 -> {:ok, enemy_definition(5)} end)
      :ok = StatusStorage.apply_status(:mob, 9999, :sc_cloaking)

      assert {:error, :target_concealed} =
               Interpreter.cast(game_state(100, %{6 => 1}), 6, 1, {:unit, 9999})
    end

    test "a TargetHidden skill begins on a hidden target" do
      stub(Catalog, :by_id, fn 6 -> {:ok, %{enemy_definition(5) | target_hidden: true}} end)
      :ok = StatusStorage.apply_status(:mob, 9999, :sc_hiding)

      assert {:ok, _} = Interpreter.cast(game_state(100, %{6 => 1}), 6, 1, {:unit, 9999})
    end

    test "a finished cast bar fails on a target that hid, not on one that cloaked" do
      stub(Catalog, :by_id, fn 6 -> {:ok, %{enemy_definition(5) | cast_time: [1_000]}} end)
      gs = game_state(100, %{6 => 1})

      assert {:casting, started, _info} = Interpreter.begin_cast(gs, 6, 1, {:unit, 9999})

      :ok = StatusStorage.apply_status(:mob, 9999, :sc_cloaking)
      assert {:ok, _} = Interpreter.complete_cast(started, 6, 1, {:unit, 9999})

      :ok = StatusStorage.apply_status(:mob, 9999, :sc_hiding)

      assert {:error, :target_concealed} =
               Interpreter.complete_cast(started, 6, 1, {:unit, 9999})
    end
  end

  test "a melee skill (range: -1) resolves to the weapon range: adjacent target is in range" do
    stub(Catalog, :by_id, fn 6 -> {:ok, enemy_definition(-1)} end)
    stub_provoke_target(9999)

    stub(SpatialIndex, :get_unit_position, fn
      :player, 9999 -> {:error, :not_found}
      :mob, 9999 -> {:ok, {11, 10, "prontera"}}
    end)

    stub(StatusInterpreter, :apply_status, fn _type, _id, _status, _params -> :ok end)

    gs = game_state(100, %{6 => 1})
    assert {:ok, _} = Interpreter.cast(gs, 6, 1, {:unit, 9999})
  end

  test "a melee skill (range: -1) resolves to the weapon range: a 3-cell target is out of range" do
    stub(Catalog, :by_id, fn 6 -> {:ok, enemy_definition(-1)} end)

    stub(SpatialIndex, :get_unit_position, fn
      :player, 9999 -> {:error, :not_found}
      :mob, 9999 -> {:ok, {13, 10, "prontera"}}
    end)

    gs = game_state(100, %{6 => 1})
    assert {:error, :out_of_range} = Interpreter.cast(gs, 6, 1, {:unit, 9999})
  end

  test "a per-level range list resolves the range for the cast level, not the widest level" do
    stub(Catalog, :by_id, fn 6 -> {:ok, enemy_definition([3, 5, 7, 9, 11])} end)
    stub_provoke_target(9999)

    stub(SpatialIndex, :get_unit_position, fn
      :player, 9999 -> {:error, :not_found}
      :mob, 9999 -> {:ok, {17, 10, "prontera"}}
    end)

    stub(StatusInterpreter, :apply_status, fn _type, _id, _status, _params -> :ok end)

    gs = game_state(100, %{6 => 3})
    assert {:ok, _} = Interpreter.cast(gs, 6, 3, {:unit, 9999})
  end

  # A player's reach is the client's circular distance, which counts a straight
  # line of n cells as n - 1: range 7 reaches 8 cells and stops at 9.
  test "a per-level range list rejects a cast one cell beyond the cast level's range" do
    stub(Catalog, :by_id, fn 6 -> {:ok, enemy_definition([3, 5, 7, 9, 11])} end)

    stub(SpatialIndex, :get_unit_position, fn
      :player, 9999 -> {:error, :not_found}
      :mob, 9999 -> {:ok, {19, 10, "prontera"}}
    end)

    gs = game_state(100, %{6 => 3})
    assert {:error, :out_of_range} = Interpreter.cast(gs, 6, 3, {:unit, 9999})
  end

  test "a per-level range list at a lower level does not fall back to the widest level's range" do
    stub(Catalog, :by_id, fn 6 -> {:ok, enemy_definition([3, 5, 7, 9, 11])} end)

    stub(SpatialIndex, :get_unit_position, fn
      :player, 9999 -> {:error, :not_found}
      :mob, 9999 -> {:ok, {15, 10, "prontera"}}
    end)

    gs = game_state(100, %{6 => 1})
    assert {:error, :out_of_range} = Interpreter.cast(gs, 6, 1, {:unit, 9999})
  end

  describe "effective_range/3" do
    test "resolves a flat range regardless of level" do
      definition = enemy_definition(9)
      gs = game_state(100, %{})

      assert Interpreter.effective_range(definition, gs, 1) == 9
      assert Interpreter.effective_range(definition, gs, 10) == 9
    end

    test "resolves a per-level list at the cast level" do
      definition = enemy_definition([3, 5, 7, 9, 11])
      gs = game_state(100, %{})

      assert Interpreter.effective_range(definition, gs, 1) == 3
      assert Interpreter.effective_range(definition, gs, 3) == 7
      assert Interpreter.effective_range(definition, gs, 5) == 11
    end

    test "a negative range counts its cells, not the caster's weapon reach" do
      definition = enemy_definition(-2)
      gs = game_state(100, %{})

      assert Interpreter.effective_range(definition, gs, 1) == 2
    end

    test "the range is capped at 14 cells before Vulture's Eye" do
      assert Interpreter.effective_range(enemy_definition(18), game_state(100, %{}), 1) == 14

      definition = %{enemy_definition(18) | vulture_range: true}
      assert Interpreter.effective_range(definition, game_state(100, %{44 => 7}), 1) == 21
    end

    test "a vulture_range skill gains the caster's Vulture's Eye level" do
      definition = %{enemy_definition(9) | vulture_range: true}

      assert Interpreter.effective_range(definition, game_state(100, %{44 => 7}), 1) == 16
    end

    test "a vulture_range skill is unchanged for a caster who has not learned it" do
      definition = %{enemy_definition(9) | vulture_range: true}

      assert Interpreter.effective_range(definition, game_state(100, %{}), 1) == 9
    end

    test "a skill without the flag ignores the caster's Vulture's Eye" do
      definition = enemy_definition(9)

      assert Interpreter.effective_range(definition, game_state(100, %{44 => 7}), 1) == 9
    end

    test "a mob caster gains nothing from the flag" do
      definition = %{enemy_definition(9) | vulture_range: true}

      mob =
        struct(MobState, instance_id: 5000, mob_data: Aesir.TestMob.definition(skill_range: 9))
        |> Aesir.TestMob.publish()

      assert Interpreter.effective_range(definition, mob, 1) == 9
    end
  end

  test "an enemy skill targeting another player is rejected as :invalid_target" do
    stub(Catalog, :by_id, fn 6 -> {:ok, enemy_definition(9)} end)

    stub(SpatialIndex, :get_unit_position, fn
      :mob, 9999 -> {:error, :not_found}
      :player, 9999 -> {:ok, {12, 10, "prontera"}}
    end)

    gs = game_state(100, %{6 => 1})
    assert {:error, :invalid_target} = Interpreter.cast(gs, 6, 1, {:unit, 9999})
  end

  test "an enemy skill aimed at the caster is rejected as :invalid_target" do
    stub(Catalog, :by_id, fn 6 -> {:ok, enemy_definition(9)} end)

    gs = game_state(100, %{6 => 1})
    assert {:error, :invalid_target} = Interpreter.cast(gs, 6, 1, :self)
  end

  test "an enemy skill rejects a player target when a mob shares its ID" do
    stub(Catalog, :by_id, fn 6 -> {:ok, enemy_definition(9)} end)

    stub(SpatialIndex, :get_unit_position, fn
      :mob, 9999 -> {:ok, {12, 10, "prontera"}}
      :player, 9999 -> {:ok, {12, 10, "prontera"}}
    end)

    gs = game_state(100, %{6 => 1})
    assert {:error, :invalid_target} = Interpreter.cast(gs, 6, 1, {:unit, 9999})
  end

  test "an enemy skill targeting a mob on another map returns :different_map" do
    stub(Catalog, :by_id, fn 6 -> {:ok, enemy_definition(9)} end)

    stub(SpatialIndex, :get_unit_position, fn
      :player, 9999 -> {:error, :not_found}
      :mob, 9999 -> {:ok, {12, 10, "geffen"}}
    end)

    gs = game_state(100, %{6 => 1})
    assert {:error, :different_map} = Interpreter.cast(gs, 6, 1, {:unit, 9999})
  end

  describe "skill-unit targets (Ice Wall, etc.)" do
    test "an enemy skill accepts a targetable skill-unit cell and proceeds to behavior" do
      stub(Catalog, :by_id, fn 6 -> {:ok, enemy_definition(9)} end)

      target_id = SkillUnitId.first()
      # Resolve returns the real skill-unit type; sm_provoke must carry that
      # unit_type through to apply_status (not re-derive it via caster-only helpers).
      stub(TargetResolver, :resolve, fn ^target_id ->
        {:ok, self(), struct(MobState, instance_id: target_id, hp: 1), :skill_unit}
      end)

      stub(Combat, :resolve_target_position, fn ^target_id ->
        {:ok, :skill_unit, {14, 10, "prontera"}}
      end)

      stub(StatusInterpreter, :apply_status, fn _type, _id, _status, _params -> :ok end)

      gs = game_state(100, %{6 => 1})
      assert {:ok, _} = Interpreter.cast(gs, 6, 1, {:unit, target_id})
    end

    test "an enemy skill fizzles with :target_not_found for an unresolved skill-unit id" do
      stub(Catalog, :by_id, fn 6 -> {:ok, enemy_definition(9)} end)

      target_id = SkillUnitId.first()
      stub(Combat, :resolve_target_position, fn ^target_id -> {:error, :target_not_found} end)

      gs = game_state(100, %{6 => 1})
      assert {:error, :target_not_found} = Interpreter.cast(gs, 6, 1, {:unit, target_id})
    end

    test "an enemy skill still accepts a mob target routed through Combat.resolve_target_position" do
      stub(Catalog, :by_id, fn 6 -> {:ok, enemy_definition(9)} end)
      stub_provoke_target(9999)
      stub(Combat, :resolve_target_position, fn 9999 -> {:ok, :mob, {14, 10, "prontera"}} end)
      stub(StatusInterpreter, :apply_status, fn _type, _id, _status, _params -> :ok end)

      gs = game_state(100, %{6 => 1})
      assert {:ok, _} = Interpreter.cast(gs, 6, 1, {:unit, 9999})
    end

    test "an enemy skill still rejects a player target routed through Combat.resolve_target_position" do
      stub(Catalog, :by_id, fn 6 -> {:ok, enemy_definition(9)} end)
      stub(Combat, :resolve_target_position, fn 9999 -> {:ok, :player, {14, 10, "prontera"}} end)

      gs = game_state(100, %{6 => 1})
      assert {:error, :invalid_target} = Interpreter.cast(gs, 6, 1, {:unit, 9999})
    end
  end

  describe "versus player targets for :target_enemy" do
    setup do
      stub(Catalog, :by_id, fn 6 -> {:ok, enemy_definition(9)} end)
      :ok
    end

    test "accepts a hostile player when the runtime :pvp flag is set" do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)
      on_exit(fn -> :ok = MapFlags.clear_runtime("prontera", :pvp) end)

      register_player(7001)
      stub(StatusInterpreter, :apply_status, fn _type, _id, _status, _params -> :ok end)

      gs = game_state(100, %{6 => 1})
      assert {:ok, _} = Interpreter.cast(gs, 6, 1, {:unit, 7001})
    end

    test "a timed cast at an invincible player begins, then fails at completion unpaid" do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)
      on_exit(fn -> :ok = MapFlags.clear_runtime("prontera", :pvp) end)

      stub(Catalog, :by_id, fn 6 -> {:ok, %{enemy_definition(9) | cast_time: [1_000]}} end)
      register_player(7001, %{invincible_timer: make_ref()})
      gs = game_state(100, %{6 => 1})

      assert {:casting, started, _info} = Interpreter.begin_cast(gs, 6, 1, {:unit, 7001})

      assert {:error, :target_invincible} =
               Interpreter.complete_cast(started, 6, 1, {:unit, 7001})
    end

    test "rejects a player on a non-versus map" do
      register_player(7001)

      gs = game_state(100, %{6 => 1})
      assert {:error, :invalid_target} = Interpreter.cast(gs, 6, 1, {:unit, 7001})
    end

    test "rejects a party-protected player on a :pvp map" do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)
      on_exit(fn -> :ok = MapFlags.clear_runtime("prontera", :pvp) end)

      register_player(7001, %{party_id: 10})

      gs = %{game_state(100, %{6 => 1}) | party_id: 10}
      assert {:error, :invalid_target} = Interpreter.cast(gs, 6, 1, {:unit, 7001})
    end

    test "rejects a guild-protected player on a :pvp map" do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)
      on_exit(fn -> :ok = MapFlags.clear_runtime("prontera", :pvp) end)

      register_player(7001, %{guild_id: 20})

      gs = %{game_state(100, %{6 => 1}) | guild_id: 20}
      assert {:error, :invalid_target} = Interpreter.cast(gs, 6, 1, {:unit, 7001})
    end

    test "fails cleanly when the player vanishes before typed re-resolution" do
      stub(Combat, :resolve_target_position, fn 7001 ->
        {:ok, :player, {14, 10, "prontera"}}
      end)

      gs = game_state(100, %{6 => 1})
      assert {:error, :invalid_target} = Interpreter.cast(gs, 6, 1, {:unit, 7001})
    end
  end

  test ":self skills bypass the range check" do
    stub(StatusInterpreter, :apply_status, fn :player, 1000, :sc_increaseagi, _params -> :ok end)

    gs = game_state(100, %{29 => 1})
    assert {:ok, _} = Interpreter.cast(gs, 29, 1, :self)
  end

  defp unit_definition(target_type, range) do
    %Definition{
      id: 6,
      name: :sm_provoke,
      display_name: "Unit Target Test",
      max_level: 10,
      target_type: target_type,
      damage_type: :no_damage,
      range: range,
      sp_cost: List.duplicate(9, 10)
    }
  end

  test ":target_any skill accepts a unit target and proceeds to behavior" do
    stub(Catalog, :by_id, fn 6 -> {:ok, unit_definition(:target_any, 9)} end)
    stub(SpatialIndex, :get_unit_position, fn :player, 9999 -> {:ok, {14, 10, "prontera"}} end)
    stub(SmProvoke, :cast, fn caster, {:unit, 9999}, 1, _definition -> {:ok, caster} end)

    gs = game_state(100, %{6 => 1})
    assert {:ok, _} = Interpreter.cast(gs, 6, 1, {:unit, 9999})
  end

  test ":target_any skill accepts :self target" do
    stub(Catalog, :by_id, fn 6 -> {:ok, unit_definition(:target_any, 9)} end)
    stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)

    gs = game_state(100, %{6 => 1})
    assert {:ok, _} = Interpreter.cast(gs, 6, 1, :self)
  end

  test ":target_any skill rejects an out-of-range unit target" do
    stub(Catalog, :by_id, fn 6 -> {:ok, unit_definition(:target_any, 5)} end)

    stub(SpatialIndex, :get_unit_position, fn
      :player, 9999 -> {:error, :not_found}
      :mob, 9999 -> {:ok, {20, 20, "prontera"}}
    end)

    gs = game_state(100, %{6 => 1})
    assert {:error, :out_of_range} = Interpreter.cast(gs, 6, 1, {:unit, 9999})
  end

  test "ally skill cast on another unit proceeds to behavior" do
    stub(Catalog, :by_id, fn 6 -> {:ok, unit_definition(:target_ally, 9)} end)
    stub_provoke_target(9999)
    stub(SpatialIndex, :get_unit_position, fn :player, 9999 -> {:ok, {14, 10, "prontera"}} end)
    stub(StatusInterpreter, :apply_status, fn _type, _id, _status, _params -> :ok end)

    gs = game_state(100, %{6 => 1})
    assert {:ok, _} = Interpreter.cast(gs, 6, 1, {:unit, 9999})
  end

  defp ground_definition(range) do
    %Definition{
      id: 6,
      name: :sm_provoke,
      display_name: "Ground Test",
      max_level: 10,
      target_type: :ground,
      damage_type: :no_damage,
      range: range,
      sp_cost: List.duplicate(9, 10)
    }
  end

  defp put_walkable_map do
    map = MapData.new("prontera", 20, 20)
    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", map})
  end

  test "ground casts allow Ice Wall contributions" do
    put_walkable_map()
    stub(Catalog, :by_id, fn 6 -> {:ok, ground_definition(9)} end)
    stub(SmProvoke, :cast, fn caster, {:ground, 12, 12}, 1, _definition -> {:ok, caster} end)

    gs = game_state(100, %{6 => 1})
    :ok = Cell.put("prontera", 12, 12, :icewall, 1, blocks_movement: true)

    assert {:ok, _} = Interpreter.cast(gs, 6, 1, {:ground, 12, 12})
  end

  test "ground cast succeeds for a target_type: :ground definition" do
    put_walkable_map()
    stub(Catalog, :by_id, fn 6 -> {:ok, ground_definition(9)} end)
    stub(SmProvoke, :cast, fn caster, {:ground, 12, 12}, 1, _definition -> {:ok, caster} end)

    gs = game_state(100, %{6 => 1})
    assert {:ok, _} = Interpreter.cast(gs, 6, 1, {:ground, 12, 12})
  end

  test "ground cast on a non-ground definition returns :invalid_target" do
    stub(Catalog, :by_id, fn 6 -> {:ok, enemy_definition(9)} end)

    gs = game_state(100, %{6 => 1})
    assert {:error, :invalid_target} = Interpreter.cast(gs, 6, 1, {:ground, 12, 12})
  end

  test "ground cast beyond definition.range returns :out_of_range" do
    stub(Catalog, :by_id, fn 6 -> {:ok, ground_definition(5)} end)

    gs = game_state(100, %{6 => 1})
    assert {:error, :out_of_range} = Interpreter.cast(gs, 6, 1, {:ground, 50, 50})
  end

  test "ground cast onto a non-walkable cell reaches the skill" do
    map =
      MapData.new("prontera", 20, 20)
      |> MapData.set_cell(12, 12, GatType.wall())

    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", map})
    stub(Catalog, :by_id, fn 6 -> {:ok, ground_definition(9)} end)
    stub(SmProvoke, :cast, fn caster, {:ground, 12, 12}, 1, _definition -> {:ok, caster} end)

    gs = game_state(100, %{6 => 1})
    assert {:ok, _} = Interpreter.cast(gs, 6, 1, {:ground, 12, 12})
  end

  # A self-targeted instant skill: target_ally bypasses range, cast_time [0] is
  # instant. SmProvoke is the catalog-registered behavior for id 6.
  defp instant_definition do
    %Definition{
      id: 6,
      name: :sm_provoke,
      display_name: "Instant Test",
      max_level: 10,
      target_type: :target_ally,
      damage_type: :no_damage,
      element: :neutral,
      range: 9,
      sp_cost: List.duplicate(9, 10),
      cast_time: [0],
      cooldown: [5_000]
    }
  end

  describe "dynamic after-cast delay seam" do
    @delay_definition %Definition{
      id: 29,
      name: :cost_skill,
      display_name: "Cost Skill",
      max_level: 1,
      target_type: :self,
      sp_cost: [0],
      after_cast_delay: [1_000]
    }

    setup do
      stub(Catalog, :by_id, fn 29 -> {:ok, @delay_definition} end)
      stub(Catalog, :active_module_for, fn :cost_skill -> {:ok, DynamicDelaySkill} end)
      :ok
    end

    test "an implementing skill can drop its after-cast delay for this cast" do
      Process.put(:interpreter_test_delay, 0)

      assert {:ok, updated} = Interpreter.complete_cast(game_state(50, %{29 => 1}), 29, 1, :self)
      assert updated.act_delay_until == 0
    end

    test "an implementing skill's delay goes through the ordinary delay pipeline" do
      Process.put(:interpreter_test_delay, 4_000)
      before = System.monotonic_time(:millisecond)

      assert {:ok, updated} =
               Interpreter.complete_cast(
                 game_state(50, %{29 => 1}, %{delay_rate: -50}),
                 29,
                 1,
                 :self
               )

      assert updated.act_delay_until >= before + 2_000
      assert updated.act_delay_until < before + 2_100
    end
  end

  describe "dynamic cast-time seam" do
    @timing_definition %Definition{
      id: 29,
      name: :cost_skill,
      display_name: "Cost Skill",
      max_level: 1,
      target_type: :self,
      sp_cost: [0],
      cast_time: [1_000],
      fixed_cast_time: [400]
    }

    test "an implementing skill can zero its cast time from context" do
      stub(Catalog, :by_id, fn 29 -> {:ok, @timing_definition} end)
      stub(Catalog, :active_module_for, fn :cost_skill -> {:ok, DynamicCastTimeSkill} end)

      Process.put(:interpreter_test_instant_cast?, true)
      assert {:instant, _gs} = Interpreter.begin_cast(game_state(50, %{29 => 1}), 29, 1, :self)

      Process.put(:interpreter_test_instant_cast?, false)

      assert {:casting, _gs, info} =
               Interpreter.begin_cast(game_state(50, %{29 => 1}), 29, 1, :self)

      assert info.fixed == mode_value(400, 0)
      assert info.total > info.fixed
    end

    @tag game_mode: :pre_renewal
    test "classic: a skill without a cast keeps Suffragium, which a zero cast time ends" do
      gs = no_cast_skill(cast_ready_state(50, %{29 => 1}))

      :ok =
        StatusStorage.apply_status(:player, 1000, :sc_suffragium,
          duration: 30_000,
          val1: 3,
          state: %{cast_time_reduction: 45}
        )

      Process.put(:interpreter_test_no_cast?, true)
      assert {:instant, _gs} = Interpreter.begin_cast(gs, 29, 1, :self)
      assert StatusStorage.has_status?(:player, 1000, :sc_suffragium)

      Process.put(:interpreter_test_no_cast?, false)
      Process.put(:interpreter_test_instant_cast?, true)
      assert {:instant, _gs} = Interpreter.begin_cast(gs, 29, 1, :self)
      refute StatusStorage.has_status?(:player, 1000, :sc_suffragium)
    after
      Process.delete(:interpreter_test_no_cast?)
      Process.delete(:interpreter_test_instant_cast?)
    end

    @tag game_mode: :renewal
    test "renewal: a skill without a cast keeps its Foresight charge, which a zero cast time spends" do
      gs = no_cast_skill(cast_ready_state(50, %{29 => 1}))

      :ok =
        StatusStorage.apply_status(:player, 1000, :sc_memorize,
          duration: 300_000,
          val1: 5,
          val2: 5,
          state: %{charges: 5}
        )

      Process.put(:interpreter_test_no_cast?, true)
      assert {:instant, _gs} = Interpreter.begin_cast(gs, 29, 1, :self)
      assert %{val2: 5} = StatusStorage.get_status(:player, 1000, :sc_memorize)

      Process.put(:interpreter_test_no_cast?, false)
      Process.put(:interpreter_test_instant_cast?, true)
      assert {:instant, _gs} = Interpreter.begin_cast(gs, 29, 1, :self)
      assert %{val2: 4} = StatusStorage.get_status(:player, 1000, :sc_memorize)
    after
      Process.delete(:interpreter_test_no_cast?)
      Process.delete(:interpreter_test_instant_cast?)
    end

    test "a non-implementing skill keeps its declared cast time byte-identical" do
      stub(Catalog, :by_id, fn 29 -> {:ok, @timing_definition} end)
      stub(Catalog, :active_module_for, fn :cost_skill -> {:ok, StaticCostSkill} end)

      assert {:casting, _gs, info} =
               Interpreter.begin_cast(game_state(50, %{29 => 1}), 29, 1, :self)

      expected =
        CastTime.compute(@timing_definition, 1, %{
          dex: 1,
          int: 1,
          varcast_reductions: [],
          varcast_rate: 0,
          fixed_cast: 0
        })

      assert info.fixed == expected.fixed
      assert info.total == expected.total
    end
  end

  describe "real cast attempts" do
    @tag game_mode: :pre_renewal
    test "classic failed target still consumes early Foresight but preflight does not" do
      gs = game_state(100, %{14 => 1})

      gs =
        put_in(gs.stats.progression, %{
          gs.stats.progression
          | job_id: 0,
            job_level: 1,
            base_level: 1
        })

      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 -> %{} end)

      stub(ModifierCalculator, :get_all_modifiers_with_target, fn :player, 1000, _target ->
        %{}
      end)

      :ok =
        StatusStorage.apply_status(:player, 1000, :sc_memorize,
          val2: 5,
          state: %{charges: 5, cast_time_reduction: 50}
        )

      :ok =
        StatusStorage.apply_status(:player, 1000, :sc_suffragium,
          state: %{cast_time_reduction: 45}
        )

      assert {:error, _reason} = Interpreter.preflight_cast(gs, 14, 1, {:unit, 99_999})
      assert StatusStorage.get_status(:player, 1000, :sc_memorize).state.charges == 5

      assert {:error, _reason, %PlayerState{}} =
               Interpreter.begin_cast(gs, 14, 1, {:unit, 99_999})

      assert StatusStorage.get_status(:player, 1000, :sc_memorize).state.charges == 4
      assert StatusStorage.has_status?(:player, 1000, :sc_suffragium)
    end

    @tag game_mode: :renewal
    test "renewal failed target leaves Foresight unconsumed" do
      gs = game_state(100, %{14 => 1})
      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 -> %{} end)

      :ok =
        StatusStorage.apply_status(:player, 1000, :sc_memorize,
          val2: 5,
          state: %{charges: 5, cast_time_reduction: 50}
        )

      assert {:error, _reason} = Interpreter.begin_cast(gs, 14, 1, {:unit, 99_999})
      assert StatusStorage.get_status(:player, 1000, :sc_memorize).state.charges == 5
    end
  end

  describe "ground unit placement" do
    defp store_groups(skill_name, skill_id, count) do
      for index <- 1..count do
        :ok =
          Storage.insert(%Group{
            group_id: skill_id * 100 + index,
            skill_id: skill_id,
            skill_name: skill_name,
            level: 1,
            caster_type: :player,
            caster_id: 1000,
            map_name: "prontera",
            center: {index * 3, 2},
            cells: [{index * 3, 2}],
            visibility: :public,
            expires_at: 1_000_000,
            state: %{}
          })
      end
    end

    test "a player holding three Fire Walls is refused when the cast starts" do
      put_walkable_map()
      store_groups(:mg_firewall, 18, 3)
      gs = game_state(100, %{18 => 10})

      assert {:error, :unit_placement_refused} =
               Interpreter.begin_cast(gs, 18, 1, {:ground, 12, 12})
    end

    test "an instant ground cast past its limit is refused before anything is spent" do
      put_walkable_map()
      store_groups(:wz_quagmire, 92, 3)
      gs = game_state(100, %{92 => 5})

      assert {:error, :unit_placement_refused} =
               Interpreter.begin_cast(gs, 92, 1, {:ground, 12, 12})
    end

    test "an on-skill ground proc checks the skill whose use fired it" do
      store_groups(:mg_firewall, 18, 3)
      gs = game_state(100, %{})

      assert {:error, :unit_placement_refused} =
               Interpreter.proc_cast(gs, 92, 1, {:ground, 12, 12}, placement_skill: 18)
    end
  end

  describe "cast-begin and cast-end requirements" do
    @blue_gemstone [%{id: 717, amount: 1}]

    defp gem(amount), do: %InventoryItem{nameid: 717, amount: amount, equip: 0}

    defp without_items(game_state),
      do: Map.merge(game_state, %{inventory: %{}, pending_inventory_persist: []})

    defp cost_definition(attrs) do
      struct(
        %Definition{
          id: 29,
          name: :cost_skill,
          display_name: "Cost Skill",
          max_level: 1,
          target_type: :self,
          sp_cost: [10],
          cast_time: [1_000]
        },
        attrs
      )
    end

    defp stub_cost_skill(definition, module) do
      stub(Catalog, :by_id, fn 29 -> {:ok, definition} end)
      stub(Catalog, :active_module_for, fn :cost_skill -> {:ok, module} end)
    end

    test "an instant ground cast checks SP, then its placement, then its items" do
      put_walkable_map()
      store_groups(:wz_quagmire, 92, 3)
      quagmire = %{WzQuagmire.definition() | item_cost: @blue_gemstone}
      stub(Catalog, :by_id, fn 92 -> {:ok, quagmire} end)
      gs = without_items(game_state(100, %{92 => 5}))

      assert {:error, :insufficient_sp} =
               Interpreter.begin_cast(
                 put_in(gs.stats.current_state.sp, 0),
                 92,
                 1,
                 {:ground, 12, 12}
               )

      assert {:error, :unit_placement_refused} =
               Interpreter.begin_cast(gs, 92, 1, {:ground, 12, 12})
    end

    test "an instant ground cast placed within its limit reports its missing item" do
      put_walkable_map()
      quagmire = %{WzQuagmire.definition() | item_cost: @blue_gemstone}
      stub(Catalog, :by_id, fn 92 -> {:ok, quagmire} end)
      gs = without_items(game_state(100, %{92 => 5}))

      assert {:error, :missing_catalyst} = Interpreter.begin_cast(gs, 92, 1, {:ground, 12, 12})
    end

    test "an instant unit cast checks SP, then its cast-end target, then its items" do
      definition = %{instant_definition() | item_cost: @blue_gemstone}
      stub(Catalog, :by_id, fn 6 -> {:ok, definition} end)
      reject(&SmProvoke.cast/4)
      gs = without_items(game_state(100, %{6 => 1}))

      stub(Targeting, :castend_refused?, fn _caster, :self, _definition -> true end)

      assert {:error, :insufficient_sp} =
               Interpreter.begin_cast(put_in(gs.stats.current_state.sp, 0), 6, 1, :self)

      assert {:error, :target_invincible} = Interpreter.begin_cast(gs, 6, 1, :self)

      stub(Targeting, :castend_refused?, fn _caster, :self, _definition -> false end)

      assert {:error, :missing_catalyst} = Interpreter.begin_cast(gs, 6, 1, :self)
    end

    test "an instant cast runs its cast-start effects before its cast-end checks" do
      test_pid = self()
      stub(Catalog, :by_id, fn 6 -> {:ok, instant_definition()} end)
      stub(Targeting, :castend_refused?, fn _caster, :self, _definition -> true end)

      stub(StatusInterpreter, :on_committed_action, fn :player, 1000, {:skill, 6} ->
        send(test_pid, :cast_started)
        :unchanged
      end)

      assert {:error, :target_invincible} =
               Interpreter.begin_cast(game_state(100, %{6 => 1}), 6, 1, :self)

      assert_received :cast_started
    end

    test "a timed cast checks its items and HP when it ends, not when it starts" do
      stub_cost_skill(cost_definition(item_cost: @blue_gemstone, hp_cost: [100]), StaticCostSkill)
      gs = without_items(game_state(100, %{29 => 1}))

      assert {:casting, ^gs, _info} = Interpreter.begin_cast(gs, 29, 1, :self)
      assert {:error, :insufficient_hp} = Interpreter.complete_cast(gs, 29, 1, :self)

      healthy = put_in(gs.stats.current_state.hp, 101)
      assert {:error, :missing_catalyst} = Interpreter.complete_cast(healthy, 29, 1, :self)
      refute_received {:cost_skill_sp, _}
    end

    test "a timed completion skips the SP check but still checks its items" do
      stub_cost_skill(cost_definition(item_cost: @blue_gemstone), StaticCostSkill)
      gs = without_items(game_state(100, %{29 => 1}))
      depleted = put_in(gs.stats.current_state.sp, 0)

      assert {:error, :insufficient_sp} = Interpreter.begin_cast(depleted, 29, 1, :self)
      assert {:error, :missing_catalyst} = Interpreter.complete_cast(depleted, 29, 1, :self)
    end

    test "a skill's own cast-end requirement runs at the cast end, before HP" do
      stub_cost_skill(cost_definition(hp_cost: [100]), CastEndRequirementSkill)
      Process.put(:interpreter_test_castend_requirement, {:error, :requirement_unmet})
      gs = game_state(100, %{29 => 1})

      assert {:casting, ^gs, _info} = Interpreter.begin_cast(gs, 29, 1, :self)
      refute_received :castend_requirement_checked

      assert {:error, :requirement_unmet} = Interpreter.complete_cast(gs, 29, 1, :self)
      assert_received :castend_requirement_checked

      Process.put(:interpreter_test_castend_requirement, :ok)
      assert {:error, :insufficient_hp} = Interpreter.complete_cast(gs, 29, 1, :self)
    end

    test "a timed cast checks its weapon again when it ends" do
      stub_cost_skill(cost_definition(require_weapon: [:musical]), StaticCostSkill)

      assert {:error, :wrong_weapon} =
               Interpreter.complete_cast(game_state(100, %{29 => 1}), 29, 1, :self)

      refute_received {:cost_skill_sp, _}
    end

    test "an effect failing after the requirement still spends it and arms the delay" do
      definition =
        cost_definition(cast_time: [0], after_cast_delay: [1_000], item_cost: @blue_gemstone)

      stub_cost_skill(definition, SpentFailureSkill)
      gs = Map.merge(game_state(100, %{29 => 1}), %{inventory: %{0 => gem(1)}})

      assert {:failed, spent, :no_effect} = Interpreter.begin_cast(gs, 29, 1, :self)
      assert spent.stats.current_state.sp == 90
      assert spent.inventory == %{}
      assert spent.act_delay_until > System.monotonic_time(:millisecond)

      stub_cost_skill(%{definition | cast_time: [1_000]}, SpentFailureSkill)
      assert {:failed, timed, :no_effect} = Interpreter.complete_cast(gs, 29, 1, :self)
      assert timed.stats.current_state.sp == 90
    end

    test "Fire Pillar spends its gemstone on an ordinary cast and keeps it on an item cast" do
      put_walkable_map()
      stub(SkillUnit, :place, fn _caster, :wz_firepillar, _level, {12, 12} -> {:ok, :group} end)
      gs = Map.merge(game_state(100, %{80 => 6}), %{inventory: %{0 => gem(2)}})

      assert {:ok, cast} = Interpreter.complete_cast(gs, 80, 6, {:ground, 12, 12})
      assert Inventory.held_amount(cast.inventory, 717) == 1

      assert {:ok, item} = Interpreter.complete_item_cast(gs, 80, 6, {:ground, 12, 12})
      assert Inventory.held_amount(item.inventory, 717) == 2

      assert {:error, :missing_catalyst} =
               Interpreter.complete_cast(%{gs | inventory: %{}}, 80, 6, {:ground, 12, 12})

      assert {:ok, _low} =
               Interpreter.complete_cast(%{gs | inventory: %{}}, 80, 5, {:ground, 12, 12})
    end

    test "a completion spends at most the zeny the caster holds" do
      stub_cost_skill(cost_definition(zeny_cost: [100]), StaticCostSkill)
      gs = %{game_state(100, %{29 => 1}) | zeny: 100}

      assert {:casting, ^gs, _info} = Interpreter.begin_cast(gs, 29, 1, :self)
      assert {:ok, updated} = Interpreter.complete_cast(%{gs | zeny: 40}, 29, 1, :self)
      assert updated.zeny == 0
    end
  end

  describe "begin_cast/4" do
    test "instant skill runs the behavior, deducts SP, and sets the cooldown" do
      stub(Catalog, :by_id, fn 6 -> {:ok, instant_definition()} end)
      stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)

      gs = game_state(100, %{6 => 1})

      assert {:instant, updated} = Interpreter.begin_cast(gs, 6, 1, :self)
      assert updated.stats.current_state.sp == 100 - 9
      assert Map.has_key?(updated.skill_cooldowns, 6)
    end

    # al_incagi (id 29) is the real catalog skill with cast_time 800ms and a
    # non-ground :self target, exercising the timed branch without a Catalog stub.
    test "timed skill returns :casting without deducting SP or setting a cooldown" do
      reject(&StatusInterpreter.apply_status/4)

      gs = game_state(100, %{29 => 1})

      assert {:casting, returned, info} = Interpreter.begin_cast(gs, 29, 1, :self)
      assert returned == gs
      assert returned.stats.current_state.sp == 100
      assert returned.skill_cooldowns == %{}

      assert info.skill_id == 29
      assert info.level == 1
      assert info.target == :self
      assert info.element == :neutral
      assert info.total > 0
      assert info.fixed >= 0
      assert info.fixed <= info.total
    end

    test "insufficient SP returns :insufficient_sp before computing cast time" do
      reject(&StatusInterpreter.apply_status/4)

      assert {:error, :insufficient_sp} =
               Interpreter.begin_cast(game_state(1, %{29 => 1}), 29, 1, :self)
    end

    test "Suffragium reduces variable timing without changing fixed time" do
      reject(&StatusInterpreter.apply_status/4)
      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 -> %{} end)

      stub(ModifierCalculator, :get_all_modifiers_with_target, fn :player, 1000, _target ->
        %{}
      end)

      gs = cast_ready_state(100, %{29 => 1})

      stub(StatusStorage, :get_unit_statuses, fn :player, 1000 -> [] end)
      assert {:casting, _gs, unreduced} = Interpreter.begin_cast(gs, 29, 1, :self)

      stub(StatusStorage, :get_unit_statuses, fn :player, 1000 ->
        [%StatusEntry{type: :sc_suffragium, state: %{cast_time_reduction: 45}}]
      end)

      assert {:casting, _gs, reduced} = Interpreter.begin_cast(gs, 29, 1, :self)

      assert reduced.fixed == unreduced.fixed
      # Renewal keeps the explicit 200 fixed time additional to the 800 variable.
      # Classic: 1000 * (150 - 1) / 150 = 993, then 45 percent off.
      assert reduced.total - reduced.fixed == mode_value(406, 546)
      assert reduced.total < unreduced.total
    end

    @tag game_mode: :renewal
    test "Suffragium reduces variable cast time and persists through the cast lifecycle" do
      gs = game_state(100, %{29 => 1})

      stub(UnitRegistry, :get_unit_info, fn :player, 1000 -> {:ok, %{stats: gs.stats}} end)

      assert {:casting, _gs, unreduced} = Interpreter.begin_cast(gs, 29, 1, :self)

      assert {:ok, suffragium} =
               Suffragium.on_apply(
                 {:player, 1000},
                 %StatusEntry{type: :sc_suffragium, val1: 3, state: %{}},
                 %{}
               )

      :ok =
        StatusStorage.apply_status(:player, 1000, :sc_suffragium,
          duration: 30_000,
          val1: 3,
          state: suffragium.state
        )

      assert {:casting, _gs, reduced} = Interpreter.begin_cast(gs, 29, 1, :self)
      assert reduced.fixed == unreduced.fixed
      assert reduced.total - reduced.fixed == round((unreduced.total - unreduced.fixed) * 0.8)

      stub(StatusInterpreter, :apply_status, fn :player, 1000, :sc_increaseagi, _params -> :ok end)

      assert {:ok, _updated} = Interpreter.complete_cast(gs, 29, 1, :self)
      assert StatusStorage.has_status?(:player, 1000, :sc_suffragium)
    end

    @tag game_mode: :pre_renewal
    test "classic Suffragium level 3 cuts the cast by 45 percent" do
      gs = cast_ready_state(100, %{29 => 1})

      stub(UnitRegistry, :get_unit_info, fn :player, 1000 -> {:ok, %{stats: gs.stats}} end)

      assert {:casting, _gs, unreduced} = Interpreter.begin_cast(gs, 29, 1, :self)

      assert {:ok, suffragium} =
               Suffragium.on_apply(
                 {:player, 1000},
                 %StatusEntry{type: :sc_suffragium, val1: 3, state: %{}},
                 %{}
               )

      :ok =
        StatusStorage.apply_status(:player, 1000, :sc_suffragium,
          duration: 30_000,
          val1: 3,
          state: suffragium.state
        )

      assert {:casting, _gs, reduced} = Interpreter.begin_cast(gs, 29, 1, :self)
      assert reduced.fixed == unreduced.fixed
      assert reduced.total - reduced.fixed == round((unreduced.total - unreduced.fixed) * 0.55)
      refute StatusStorage.has_status?(:player, 1000, :sc_suffragium)
    end

    test "Bragi and Suffragium apply at their distinct source stages" do
      reject(&StatusInterpreter.apply_status/4)
      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 -> %{} end)

      stub(ModifierCalculator, :get_all_modifiers_with_target, fn :player, 1000, _target ->
        %{}
      end)

      gs = cast_ready_state(100, %{29 => 1})

      stub(StatusStorage, :get_unit_statuses, fn :player, 1000 -> [] end)
      assert {:casting, _gs, unreduced} = Interpreter.begin_cast(gs, 29, 1, :self)

      stub(StatusStorage, :get_unit_statuses, fn :player, 1000 ->
        [
          %StatusEntry{type: :sc_suffragium, state: %{cast_time_reduction: 30}},
          %StatusEntry{type: :sc_poembragi, state: %{cast_time_reduction: 15}}
        ]
      end)

      assert {:casting, _gs, reduced} = Interpreter.begin_cast(gs, 29, 1, :self)

      assert reduced.fixed == unreduced.fixed
      assert reduced.total - reduced.fixed == mode_value(440, 590)
      assert reduced.total < unreduced.total
    end
  end

  describe "sp_cost_rate" do
    test "a negative sp_cost_rate reduces the SP deducted at castend" do
      stub(Catalog, :by_id, fn 6 -> {:ok, instant_definition()} end)
      stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)

      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 ->
        %{sp_cost_rate: -50}
      end)

      gs = game_state(100, %{6 => 1})

      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)
      # base cost 9, -50% -> div(9 * 50, 100) = 4; single application
      assert updated.stats.current_state.sp == 100 - 4
    end

    test "floors the SP cost multiplier at 0 when the reduction exceeds 100%" do
      stub(Catalog, :by_id, fn 6 -> {:ok, instant_definition()} end)
      stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)

      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 ->
        %{sp_cost_rate: -150}
      end)

      gs = game_state(100, %{6 => 1})

      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)
      assert updated.stats.current_state.sp == 100
    end

    test "the reduced cost gates check_sp at validate time (not the raw cost)" do
      stub(Catalog, :by_id, fn 6 -> {:ok, instant_definition()} end)
      stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)

      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 ->
        %{sp_cost_rate: -50}
      end)

      # 5 SP is below the raw cost 9 but at/above the reduced cost 4
      gs = game_state(5, %{6 => 1})

      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)
      assert updated.stats.current_state.sp == 5 - 4
    end
  end

  describe "varcast_rate" do
    test "a negative varcast_rate shortens the timed cast" do
      reject(&StatusInterpreter.apply_status/4)
      gs = game_state(100, %{29 => 1})

      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 -> %{} end)
      assert {:casting, _gs, baseline} = Interpreter.begin_cast(gs, 29, 1, :self)

      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 ->
        %{varcast_rate: -50}
      end)

      assert {:casting, _gs, reduced} = Interpreter.begin_cast(gs, 29, 1, :self)

      assert reduced.fixed == baseline.fixed
      # Renewal applies the item rate after the variable stat step; classic
      # applies it before its late status step.
      assert reduced.total - reduced.fixed == mode_value(369, 496)
      assert reduced.total < baseline.total
    end
  end

  describe "equipment {:skill_cooldown, id}" do
    setup do
      stub(StatusInterpreter, :apply_status, fn :player, 1000, :sc_increaseagi, _params -> :ok end)

      stub(Catalog, :by_id, fn 29 -> {:ok, definition_with_cooldown([10_000])} end)
      :ok
    end

    test "a negative equipment cooldown delta shortens only the named skill" do
      gs = game_state(100, %{29 => 1}, %{{:skill_cooldown, 29} => -3_000})

      before = System.monotonic_time(:millisecond)
      assert {:ok, updated} = Interpreter.complete_cast(gs, 29, 1, :self)
      after_t = System.monotonic_time(:millisecond)

      expires = updated.skill_cooldowns[29]
      assert expires >= before + 7_000
      assert expires <= after_t + 7_000
    end

    test "a cooldown delta keyed on another skill leaves this skill's cooldown untouched" do
      gs = game_state(100, %{29 => 1}, %{{:skill_cooldown, 999} => -9_000})

      before = System.monotonic_time(:millisecond)
      assert {:ok, updated} = Interpreter.complete_cast(gs, 29, 1, :self)
      after_t = System.monotonic_time(:millisecond)

      expires = updated.skill_cooldowns[29]
      assert expires >= before + 10_000
      assert expires <= after_t + 10_000
    end

    test "an over-large negative delta floors the cooldown at 0 and writes no entry" do
      gs = game_state(100, %{29 => 1}, %{{:skill_cooldown, 29} => -20_000})

      assert {:ok, updated} = Interpreter.complete_cast(gs, 29, 1, :self)
      assert updated.skill_cooldowns == %{}
    end

    test "an empty equipment map leaves the base cooldown unchanged" do
      gs = game_state(100, %{29 => 1}, %{})

      before = System.monotonic_time(:millisecond)
      assert {:ok, updated} = Interpreter.complete_cast(gs, 29, 1, :self)
      after_t = System.monotonic_time(:millisecond)

      expires = updated.skill_cooldowns[29]
      assert expires >= before + 10_000
      assert expires <= after_t + 10_000
    end
  end

  describe "equipment {:skill_use_sp, id}" do
    setup do
      stub(Catalog, :by_id, fn 6 -> {:ok, instant_definition()} end)
      stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)
      :ok
    end

    test "a flat SP reduction lowers only the named skill's cost" do
      gs = game_state(100, %{6 => 1}, %{{:skill_use_sp, 6} => 3})

      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)
      assert updated.stats.current_state.sp == 100 - (9 - 3)
    end

    test "an SP reduction keyed on another skill leaves this skill's cost untouched" do
      gs = game_state(100, %{6 => 1}, %{{:skill_use_sp, 999} => 5})

      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)
      assert updated.stats.current_state.sp == 100 - 9
    end

    test "the flat reduction composes after the :sp_cost_rate percent step" do
      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 -> %{sp_cost_rate: -50} end)
      gs = game_state(100, %{6 => 1}, %{{:skill_use_sp, 6} => 3})

      # base 9, -50% -> div(9 * 50, 100) = 4; then flat -3 -> 1
      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)
      assert updated.stats.current_state.sp == 100 - 1
    end

    test "an over-large flat reduction floors the SP cost at 0" do
      gs = game_state(100, %{6 => 1}, %{{:skill_use_sp, 6} => 20})

      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)
      assert updated.stats.current_state.sp == 100
    end

    test "an empty equipment map leaves the base SP cost unchanged" do
      gs = game_state(100, %{6 => 1}, %{})

      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)
      assert updated.stats.current_state.sp == 100 - 9
    end
  end

  describe "equipment :sp_cost_rate and {:skill_use_sp_rate, id}" do
    setup do
      stub(Catalog, :by_id, fn 6 -> {:ok, instant_definition()} end)
      stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)
      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 -> %{} end)
      :ok
    end

    test "the global equipment rate lowers every skill's cost" do
      gs = game_state(100, %{6 => 1}, %{sp_cost_rate: -50})

      # base 9, -50% -> div(9 * 50, 100) = 4
      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)
      assert updated.stats.current_state.sp == 100 - 4
    end

    test "a positive per-skill rate lowers only the named skill's cost" do
      gs = game_state(100, %{6 => 1}, %{{:skill_use_sp_rate, 6} => 50})

      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)
      assert updated.stats.current_state.sp == 100 - 4
    end

    test "a per-skill rate keyed on another skill leaves this skill's cost untouched" do
      gs = game_state(100, %{6 => 1}, %{{:skill_use_sp_rate, 999} => 50})

      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)
      assert updated.stats.current_state.sp == 100 - 9
    end

    test "a learned passive SP cost rate sums with the status rate" do
      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 -> %{sp_cost_rate: -10} end)
      gs = game_state(100, %{6 => 1})
      gs = put_in(gs.stats.modifiers.passive, %{sp_cost_rate: -40})

      # base 9 at -50% -> div(9 * 50, 100) = 4
      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)
      assert updated.stats.current_state.sp == 100 - 4
    end

    test "status and global rates share one step; the per-skill rate scales the result" do
      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 -> %{sp_cost_rate: -20} end)

      gs =
        game_state(100, %{6 => 1}, %{{:skill_use_sp_rate, 6} => 20, sp_cost_rate: -20})

      # base 9 at -40% -> div(9 * 60, 100) = 5; then 80% -> div(5 * 80, 100) = 4
      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)
      assert updated.stats.current_state.sp == 100 - 4
    end

    test "ordinary SP resolution runs global rate, flat, then per-skill rate for default and raw bases" do
      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 -> %{sp_cost_rate: -10} end)

      gs =
        game_state(100, %{6 => 1}, %{
          {:skill_use_sp_rate, 6} => 10,
          {:skill_use_sp, 6} => 3,
          sp_cost_rate: -10
        })

      definition = instant_definition()

      # base 9 at -20% -> div(9 * 80, 100) = 7; flat -3 -> 4; 90% -> div(4 * 90, 100) = 3
      assert Cost.resolve_sp(gs, definition, 1) == 3
      # raw 21: div(21 * 80, 100) = 16, 16 - 3 = 13, div(13 * 90, 100) = 11
      assert Cost.resolve_sp(gs, definition, 1, 21) == 11
      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)
      assert updated.stats.current_state.sp == 97
    end

    test "a stacked over-100% reduction floors the cost at 0 instead of inverting it" do
      gs = game_state(100, %{6 => 1}, %{{:skill_use_sp_rate, 6} => 150})

      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)
      assert updated.stats.current_state.sp == 100
    end
  end

  describe "equipment :fixed_cast" do
    @tag game_mode: :renewal
    test "a negative delta shortens the fixed portion and leaves the variable one alone" do
      reject(&StatusInterpreter.apply_status/4)

      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 -> %{} end)

      assert {:casting, _gs, baseline} =
               Interpreter.begin_cast(game_state(100, %{29 => 1}), 29, 1, :self)

      gs = game_state(100, %{29 => 1}, %{fixed_cast: -100})

      assert {:casting, _gs, reduced} = Interpreter.begin_cast(gs, 29, 1, :self)

      assert reduced.fixed == baseline.fixed - 100
      assert reduced.total == baseline.total - 100
    end

    @tag game_mode: :renewal
    test "an over-large negative delta floors the fixed portion at 0" do
      reject(&StatusInterpreter.apply_status/4)

      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 -> %{} end)

      assert {:casting, _gs, baseline} =
               Interpreter.begin_cast(game_state(100, %{29 => 1}), 29, 1, :self)

      gs = game_state(100, %{29 => 1}, %{fixed_cast: -100_000})

      assert {:casting, _gs, reduced} = Interpreter.begin_cast(gs, 29, 1, :self)

      assert reduced.fixed == 0
      assert reduced.total == baseline.total - baseline.fixed
    end

    @tag game_mode: :pre_renewal
    test "classic ignores the Renewal-only fixed-cast delta" do
      reject(&StatusInterpreter.apply_status/4)
      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 -> %{} end)

      assert {:casting, _gs, baseline} =
               Interpreter.begin_cast(game_state(100, %{29 => 1}), 29, 1, :self)

      gs = game_state(100, %{29 => 1}, %{fixed_cast: -100_000})
      assert {:casting, _gs, unchanged} = Interpreter.begin_cast(gs, 29, 1, :self)

      assert unchanged.fixed == 0
      assert unchanged.total == baseline.total
    end
  end

  describe "equipment :varcast_rate" do
    test "a negative global rate speeds every skill's cast" do
      reject(&StatusInterpreter.apply_status/4)

      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 -> %{} end)

      assert {:casting, _gs, baseline} =
               Interpreter.begin_cast(game_state(100, %{29 => 1}), 29, 1, :self)

      gs = game_state(100, %{29 => 1}, %{varcast_rate: -40})

      assert {:casting, _gs, reduced} = Interpreter.begin_cast(gs, 29, 1, :self)

      assert reduced.fixed == baseline.fixed
      assert reduced.total - reduced.fixed == mode_value(443, 595)
    end

    test "composes additively with the per-skill rate" do
      reject(&StatusInterpreter.apply_status/4)

      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 -> %{} end)

      assert {:casting, _gs, baseline} =
               Interpreter.begin_cast(game_state(100, %{29 => 1}), 29, 1, :self)

      gs =
        game_state(100, %{29 => 1}, %{{:skill_varcast_rate, 29} => -30, varcast_rate: -20})

      assert {:casting, _gs, reduced} = Interpreter.begin_cast(gs, 29, 1, :self)

      assert reduced.fixed == baseline.fixed
      # Renewal adds the rates; classic applies the skill and global stages separately.
      assert reduced.total - reduced.fixed == mode_value(369, 556)
    end

    test "applies to a skill the per-skill rate does not name" do
      reject(&StatusInterpreter.apply_status/4)

      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 -> %{} end)

      assert {:casting, _gs, baseline} =
               Interpreter.begin_cast(game_state(100, %{29 => 1}), 29, 1, :self)

      gs = game_state(100, %{29 => 1}, %{{:skill_varcast_rate, 999} => -50, varcast_rate: -50})

      assert {:casting, _gs, reduced} = Interpreter.begin_cast(gs, 29, 1, :self)

      assert reduced.total - reduced.fixed == mode_value(369, 496)
      assert reduced.total < baseline.total
    end
  end

  describe "equipment {:skill_varcast_rate, id}" do
    test "composes additively with the status varcast_rate: negative speeds the cast" do
      reject(&StatusInterpreter.apply_status/4)

      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 -> %{} end)

      assert {:casting, _gs, baseline} =
               Interpreter.begin_cast(game_state(100, %{29 => 1}), 29, 1, :self)

      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 -> %{varcast_rate: -25} end)
      gs = game_state(100, %{29 => 1}, %{{:skill_varcast_rate, 29} => -25})

      assert {:casting, _gs, reduced} = Interpreter.begin_cast(gs, 29, 1, :self)

      assert reduced.fixed == baseline.fixed
      assert reduced.total - reduced.fixed == mode_value(369, 558)
    end

    test "a positive equipment rate offsets a negative status rate additively" do
      reject(&StatusInterpreter.apply_status/4)

      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 -> %{} end)

      assert {:casting, _gs, baseline} =
               Interpreter.begin_cast(game_state(100, %{29 => 1}), 29, 1, :self)

      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 -> %{varcast_rate: -50} end)
      gs = game_state(100, %{29 => 1}, %{{:skill_varcast_rate, 29} => 30})

      assert {:casting, _gs, reduced} = Interpreter.begin_cast(gs, 29, 1, :self)

      assert reduced.fixed == baseline.fixed
      assert reduced.total - reduced.fixed == mode_value(591, 645)
    end

    test "a varcast rate keyed on another skill leaves this skill's cast untouched" do
      reject(&StatusInterpreter.apply_status/4)

      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 -> %{} end)

      assert {:casting, _gs, baseline} =
               Interpreter.begin_cast(game_state(100, %{29 => 1}), 29, 1, :self)

      gs = game_state(100, %{29 => 1}, %{{:skill_varcast_rate, 999} => -50})
      assert {:casting, _gs, unaffected} = Interpreter.begin_cast(gs, 29, 1, :self)

      assert unaffected.total == baseline.total
    end

    test "an empty equipment map leaves the cast time unchanged" do
      reject(&StatusInterpreter.apply_status/4)

      stub(ModifierCalculator, :get_all_modifiers, fn :player, 1000 -> %{} end)

      assert {:casting, _gs, baseline} =
               Interpreter.begin_cast(game_state(100, %{29 => 1}), 29, 1, :self)

      assert {:casting, _gs, empty} =
               Interpreter.begin_cast(game_state(100, %{29 => 1}, %{}), 29, 1, :self)

      assert empty.total == baseline.total
    end
  end

  describe "complete_cast/4" do
    setup do
      Mimic.copy(TargetResolver)
      Mimic.copy(MobState)
      :ok
    end

    test "deducts SP, runs the behavior, and sets the cooldown" do
      stub(Catalog, :by_id, fn 6 -> {:ok, instant_definition()} end)
      stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)

      gs = game_state(100, %{6 => 1})

      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)
      assert updated.stats.current_state.sp == 100 - 9
      assert Map.has_key?(updated.skill_cooldowns, 6)
    end

    test "keeps completion free of begin-only gates" do
      definition = %Definition{
        id: 6,
        name: :sm_provoke,
        display_name: "Completion Subset",
        max_level: 1,
        target_type: :passive,
        sp_cost: [0, 0],
        cooldown: [10_000, 10_000]
      }

      stub(Catalog, :by_id, fn 6 -> {:ok, definition} end)
      stub(SmProvoke, :cast, fn caster, :self, 2, _definition -> {:ok, caster} end)

      blocked = %{
        game_state(100, %{})
        | skill_cooldowns: %{6 => System.monotonic_time(:millisecond) + 10_000},
          act_delay_until: System.monotonic_time(:millisecond) + 10_000
      }

      assert {:ok, _updated} = Interpreter.complete_cast(blocked, 6, 2, :self)
    end

    test "completes a timed cast when another effect arms cooldown and action delay" do
      definition = %{instant_definition() | cast_time: [1_000]}
      stub(Catalog, :by_id, fn 6 -> {:ok, definition} end)
      stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)

      gs = game_state(100, %{6 => 1})
      assert {:casting, ^gs, _info} = Interpreter.begin_cast(gs, 6, 1, :self)

      delayed = %{
        gs
        | skill_cooldowns: %{6 => System.monotonic_time(:millisecond) + 10_000},
          act_delay_until: System.monotonic_time(:millisecond) + 10_000
      }

      assert {:ok, updated} = Interpreter.complete_cast(delayed, 6, 1, :self)
      assert updated.stats.current_state.sp == 100 - 9
    end

    test "does not check the range again when the target moved away" do
      stub(Catalog, :by_id, fn 6 -> {:ok, enemy_definition(5)} end)
      stub_provoke_target(9999)
      stub(StatusInterpreter, :apply_status, fn _type, _id, _status, _params -> :ok end)

      stub(SpatialIndex, :get_unit_position, fn
        :player, 9999 -> {:error, :not_found}
        :mob, 9999 -> {:ok, {20, 20, "prontera"}}
      end)

      gs = game_state(100, %{6 => 1})

      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, {:unit, 9999})
      assert updated.stats.current_state.sp == 91
    end

    test "fizzles with :target_not_found and spends no SP when the target is gone" do
      stub(Catalog, :by_id, fn 6 -> {:ok, enemy_definition(9)} end)
      stub(SpatialIndex, :get_unit_position, fn _type, 9999 -> {:error, :not_found} end)

      gs = game_state(100, %{6 => 1})

      assert {:error, :target_not_found} = Interpreter.complete_cast(gs, 6, 1, {:unit, 9999})
    end

    test "a stale Resurrection corpse session retains SP and its Blue Gemstone" do
      corpse = put_in(build(:player_state, action_state: :dead).stats.current_state.hp, 0)
      gs = resurrection_game_state()

      stub(TargetResolver, :resolve, fn 2_000 -> {:ok, self(), corpse, :player} end)
      stub(Combat, :resolve_target_position, fn 2_000 -> {:ok, :player, {14, 10, "prontera"}} end)
      stub(PlayerSession, :resurrect, fn _pid, 1_000, 10 -> {:error, :target_not_found} end)

      assert {:error, :target_not_found} =
               Interpreter.complete_cast(gs, 54, 1, {:unit, 2_000})

      assert gs.stats.current_state.sp == 100
      assert %{0 => %InventoryItem{nameid: 717, amount: 1}} = gs.inventory
      assert gs.pending_inventory_persist == []
    end

    test "Into the Abyss waives a Blue Gemstone for Resurrection" do
      corpse = put_in(build(:player_state, action_state: :dead).stats.current_state.hp, 0)
      gs = %{resurrection_game_state() | inventory: %{}}

      :ok = StatusStorage.apply_status(:player, 1000, :sc_intoabyss)
      stub(UnitRegistry, :get_unit_info, fn :player, 1000 -> {:ok, %{stats: %{}}} end)
      stub(TargetResolver, :resolve, fn 2_000 -> {:ok, self(), corpse, :player} end)
      stub(Combat, :resolve_target_position, fn 2_000 -> {:ok, :player, {14, 10, "prontera"}} end)
      stub(PlayerSession, :resurrect, fn _pid, 1_000, 10 -> :ok end)

      assert {:ok, updated} = Interpreter.complete_cast(gs, 54, 1, {:unit, 2_000})
      assert updated.stats.current_state.sp == 40
      assert updated.inventory == %{}
      assert updated.pending_inventory_persist == []
    end

    test "Into the Abyss neither waives nor spares an Ankle Snare trap" do
      map = MapData.new("prontera", 20, 20)
      :ets.insert(EtsTable.table_for(:map_cache), {"prontera", map})
      :ok = StatusStorage.apply_status(:player, 1000, :sc_intoabyss)

      without_trap = game_state(100, %{117 => 1})

      stub(UnitRegistry, :get_unit_info, fn :player, 1000 -> {:ok, %{stats: %{}}} end)

      assert {:error, :missing_catalyst} =
               Interpreter.complete_cast(without_trap, 117, 1, {:ground, 11, 10})

      with_trap = put_in(without_trap.inventory[0], %InventoryItem{nameid: 1065, amount: 1})

      stub(UnitRegistry, :get_unit_info, fn :player, 1000 ->
        {:ok, %{stats: %{dex: 1, int: 1, base_level: 1}}}
      end)

      assert {:ok, updated} = Interpreter.complete_cast(with_trap, 117, 1, {:ground, 11, 10})
      assert updated.inventory == %{}
      assert length(updated.pending_inventory_persist) == 1
    end

    test "catalyst check and consume resolve the same effective list across item costs" do
      stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)

      stub(UnitRegistry, :get_unit_info, fn :player, 1000 -> {:ok, %{stats: %{}}} end)

      for gemstone_id <- [715, 716, 717], trap? <- [false, true], waiver? <- [false, true] do
        item_cost =
          [%{id: gemstone_id, amount: 2}] ++
            if(trap?, do: [%{id: 1065, amount: 1}], else: [])

        definition = %{instant_definition() | item_cost: item_cost}
        stub(Catalog, :by_id, fn 6 -> {:ok, definition} end)

        if waiver? do
          :ok = StatusStorage.apply_status(:player, 1000, :sc_intoabyss)
        else
          :ok = StatusStorage.remove_status(:player, 1000, :sc_intoabyss)
        end

        full_inventory =
          item_cost
          |> Enum.with_index()
          |> Map.new(fn {%{id: id, amount: amount}, index} ->
            {index, %InventoryItem{nameid: id, amount: amount}}
          end)

        gs =
          game_state(100, %{6 => 1})
          |> Map.merge(%{inventory: full_inventory, pending_inventory_persist: []})

        assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)

        assert Inventory.held_amount(updated.inventory, gemstone_id) ==
                 if(waiver?, do: 2, else: 0)

        assert Inventory.held_amount(updated.inventory, 1065) == 0

        empty_inventory = %{gs | inventory: %{}, pending_inventory_persist: []}

        if Interpreter.effective_item_cost(gs, definition) == [] do
          assert {:ok, _updated} = Interpreter.complete_cast(empty_inventory, 6, 1, :self)
        else
          assert {:error, :missing_catalyst} =
                   Interpreter.complete_cast(empty_inventory, 6, 1, :self)
        end
      end
    end

    test "a successful corpse Resurrection charges SP and its Blue Gemstone" do
      corpse = put_in(build(:player_state, action_state: :dead).stats.current_state.hp, 0)

      stub(TargetResolver, :resolve, fn 2_000 -> {:ok, self(), corpse, :player} end)
      stub(Combat, :resolve_target_position, fn 2_000 -> {:ok, :player, {14, 10, "prontera"}} end)
      stub(PlayerSession, :resurrect, fn _pid, 1_000, 10 -> :ok end)

      assert {:ok, updated} =
               Interpreter.complete_cast(resurrection_game_state(), 54, 1, {:unit, 2_000})

      assert updated.stats.current_state.sp == 40
      assert updated.inventory == %{}
      assert length(updated.pending_inventory_persist) == 1
    end

    test "a successful offensive Resurrection charges SP and its Blue Gemstone" do
      stub_offensive_resurrection({:ok, {:mob, 2_000}})

      assert {:ok, updated} =
               Interpreter.complete_cast(resurrection_game_state(), 54, 1, {:unit, 2_000})

      assert updated.stats.current_state.sp == 40
      assert updated.inventory == %{}
      assert length(updated.pending_inventory_persist) == 1
    end

    test "a failed offensive Resurrection delivery retains SP and its Blue Gemstone" do
      gs = resurrection_game_state()
      stub_offensive_resurrection({:error, :target_not_found})

      assert {:error, :target_not_found} =
               Interpreter.complete_cast(gs, 54, 1, {:unit, 2_000})

      assert gs.stats.current_state.sp == 100
      assert %{0 => %InventoryItem{nameid: 717, amount: 1}} = gs.inventory
      assert gs.pending_inventory_persist == []
    end
  end

  defp stub_offensive_resurrection(delivery_result) do
    undead = resurrection_mob()
    combatant = %{MobState.to_combatant(undead) | race: :undead, element: {:undead, 1}}

    stub(TargetResolver, :resolve, fn 2_000 -> {:ok, self(), undead, :mob} end)
    stub(Combat, :resolve_target_position, fn 2_000 -> {:ok, :mob, {14, 10, "prontera"}} end)

    stub(MobState, :to_combatant, fn ^undead -> combatant end)

    stub(MobState, :get_stats, fn ^undead -> %{hp: 100, max_hp: 100} end)
    stub(PlayerState, :get_stats, fn _caster -> %{luk: 0, int: 0, base_level: 0} end)
    stub(Combat, :execute_magic_attack, fn _caster, 2_000, _opts -> delivery_result end)
    :rand.seed(:exsss, {100, 200, 300})
  end

  defp definition_with_act_delay(act_delay) do
    %Definition{
      id: 6,
      name: :sm_provoke,
      display_name: "Act Delay Test",
      max_level: 10,
      target_type: :target_ally,
      damage_type: :no_damage,
      element: :neutral,
      range: 9,
      sp_cost: List.duplicate(9, 10),
      cast_time: [0],
      after_cast_delay: act_delay
    }
  end

  describe "after-cast act delay" do
    test "complete_cast of a skill with a positive after_cast_delay sets act_delay_until ahead" do
      stub(Catalog, :by_id, fn 6 -> {:ok, definition_with_act_delay([500])} end)
      stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)

      gs = game_state(100, %{6 => 1})
      now = System.monotonic_time(:millisecond)

      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)
      assert updated.act_delay_until >= now + 500
    end

    test "Monk combo effect and commitment share one modifier-resolved duration" do
      gs = game_state(100, %{272 => 1}, %{delay_rate: -50})
      stats = gs.stats
      stats = %{stats | base_stats: stats.base_stats |> Map.put(:agi, 1) |> Map.put(:dex, 1)}
      stats = %{stats | derived_stats: Map.put(stats.derived_stats, :aspd, 150)}
      gs = %{gs | stats: stats}

      definition = %Definition{
        id: 272,
        name: :sm_provoke,
        display_name: "Raging Quadruple Blow",
        max_level: 5,
        target_type: :self,
        sp_cost: [0],
        after_cast_delay: [1_000]
      }

      stub(Catalog, :by_id, fn 272 -> {:ok, definition} end)

      # 1000 less 4 + 2 is 994; the -50% delay rate halves it to 497, which no
      # longer rises to the 500 ms attack motion.
      stub(SmProvoke, :cast, fn caster, :self, 1, resolved_definition ->
        assert resolved_definition.after_cast_delay == [497]

        {:ok,
         put_in(
           caster,
           [
             Access.key!(:stats),
             Access.key!(:modifiers),
             Access.key!(:equipment),
             :delay_rate
           ],
           0
         )}
      end)

      before = System.monotonic_time(:millisecond)
      assert {:ok, updated} = Interpreter.complete_cast(gs, 272, 1, :self)
      assert updated.act_delay_until >= before + 497
      assert updated.act_delay_until < before + 597
    end

    test "Champion combo skills take the AGI and DEX reduced combo delay" do
      gs = game_state(100, %{})
      stats = gs.stats
      stats = %{stats | base_stats: %{stats.base_stats | agi: 50, dex: 50}}
      stats = %{stats | derived_stats: Map.put(stats.derived_stats, :aspd, 190)}
      gs = %{gs | stats: stats}

      for id <- [371, 372] do
        definition = %Definition{
          id: id,
          name: :sm_provoke,
          display_name: "Combo",
          max_level: 1,
          target_type: :self,
          sp_cost: [0],
          after_cast_delay: [1_000]
        }

        assert Interpreter.resolved_after_cast_delay(gs, definition, 1) == 700
      end

      assert Interpreter.resolved_after_cast_delay(
               gs,
               %Definition{
                 id: 6,
                 name: :sm_provoke,
                 display_name: "Plain",
                 max_level: 1,
                 target_type: :self,
                 sp_cost: [0],
                 after_cast_delay: [1_000]
               },
               1
             ) == 1_000
    end

    test "complete_cast of a skill with no after_cast_delay leaves act_delay_until at 0" do
      stub(Catalog, :by_id, fn 6 -> {:ok, definition_with_act_delay([])} end)
      stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)

      gs = game_state(100, %{6 => 1})

      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)
      assert updated.act_delay_until == 0
    end

    test "complete_cast of a skill with a zero after_cast_delay leaves act_delay_until at 0" do
      stub(Catalog, :by_id, fn 6 -> {:ok, definition_with_act_delay([0])} end)
      stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)

      gs = game_state(100, %{6 => 1})

      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)
      assert updated.act_delay_until == 0
    end

    test "reduces the after-cast act delay by the summed :delay_reduction" do
      stub(Catalog, :by_id, fn 6 -> {:ok, definition_with_act_delay([500])} end)
      stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)

      stub(StatusStorage, :get_unit_statuses, fn :player, 1000 ->
        [%StatusEntry{type: :sc_poembragi, state: %{delay_reduction: 50}}]
      end)

      gs = game_state(100, %{6 => 1})
      stub(UnitRegistry, :get_unit_info, fn :player, 1000 -> {:ok, %{stats: gs.stats}} end)
      before = System.monotonic_time(:millisecond)

      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)

      # 50% of 500ms = 250ms; reduced delay sits below the flat 500ms value
      assert updated.act_delay_until >= before + 250
      assert updated.act_delay_until < before + 500
    end

    test "a negative equipment :delay_rate shortens the act delay" do
      stub(Catalog, :by_id, fn 6 -> {:ok, definition_with_act_delay([500])} end)
      stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)

      gs = game_state(100, %{6 => 1}, %{delay_rate: -20})
      before = System.monotonic_time(:millisecond)

      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)

      # 500ms * 0.8 = 400ms
      assert updated.act_delay_until >= before + 400
      assert updated.act_delay_until < before + 500
    end

    test "a positive equipment :delay_rate lengthens the act delay" do
      stub(Catalog, :by_id, fn 6 -> {:ok, definition_with_act_delay([500])} end)
      stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)

      gs = game_state(100, %{6 => 1}, %{delay_rate: 50})
      before = System.monotonic_time(:millisecond)

      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)

      assert updated.act_delay_until >= before + 750
    end

    test "status reductions and the equipment delay rate sum into one reduction" do
      stub(Catalog, :by_id, fn 6 -> {:ok, definition_with_act_delay([500])} end)
      stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)

      stub(StatusStorage, :get_unit_statuses, fn :player, 1000 ->
        [%StatusEntry{type: :sc_poembragi, state: %{delay_reduction: 30}}]
      end)

      gs = game_state(100, %{6 => 1}, %{delay_rate: -20})
      stub(UnitRegistry, :get_unit_info, fn :player, 1000 -> {:ok, %{stats: gs.stats}} end)
      before = System.monotonic_time(:millisecond)

      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)

      # 30% + 20% is one 50% reduction: 250 ms, not the 280 ms of 0.7 x 0.8.
      assert updated.act_delay_until >= before + 250
      assert updated.act_delay_until < before + 280
    end

    test "sums :delay_reduction across multiple statuses" do
      stub(Catalog, :by_id, fn 6 -> {:ok, definition_with_act_delay([500])} end)
      stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)

      stub(StatusStorage, :get_unit_statuses, fn :player, 1000 ->
        [
          %StatusEntry{type: :sc_poembragi, state: %{delay_reduction: 30}},
          %StatusEntry{type: :sc_poembragi, state: %{delay_reduction: 20}}
        ]
      end)

      gs = game_state(100, %{6 => 1})
      stub(UnitRegistry, :get_unit_info, fn :player, 1000 -> {:ok, %{stats: gs.stats}} end)
      before = System.monotonic_time(:millisecond)

      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)

      # 30 + 20 = 50% -> 250ms
      assert updated.act_delay_until >= before + 250
      assert updated.act_delay_until < before + 500
    end

    test "floors the reduced act delay at 0 when reductions exceed 100%" do
      stub(Catalog, :by_id, fn 6 -> {:ok, definition_with_act_delay([500])} end)
      stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)

      stub(StatusStorage, :get_unit_statuses, fn :player, 1000 ->
        [%StatusEntry{type: :sc_poembragi, state: %{delay_reduction: 150}}]
      end)

      gs = game_state(100, %{6 => 1})
      stub(UnitRegistry, :get_unit_info, fn :player, 1000 -> {:ok, %{stats: gs.stats}} end)

      assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)

      # floored delay leaves no future act delay
      assert updated.act_delay_until <= System.monotonic_time(:millisecond)
    end

    # The act delay refuses a player's request; a cast that request let through
    # (or one restarted after walking into range) does not check it again.
    test "begin_cast leaves a player's act delay to the request" do
      gs = %{
        game_state(100, %{29 => 1})
        | act_delay_until: System.monotonic_time(:millisecond) + 60_000
      }

      assert {:casting, _caster, _info} = Interpreter.begin_cast(gs, 29, 1, :self)
    end

    test "cast leaves a player's act delay to the request" do
      stub(StatusInterpreter, :apply_status, fn :player, 1000, :sc_increaseagi, _params -> :ok end)

      gs = %{
        game_state(100, %{29 => 1})
        | act_delay_until: System.monotonic_time(:millisecond) + 60_000
      }

      assert {:ok, _caster} = Interpreter.cast(gs, 29, 1, :self)
    end

    test "begin_cast succeeds when no act delay is pending" do
      stub(StatusInterpreter, :apply_status, fn :player, 1000, :sc_increaseagi, _params -> :ok end)

      gs = %{game_state(100, %{29 => 1}) | act_delay_until: 0}

      assert {:casting, _gs, _info} = Interpreter.begin_cast(gs, 29, 1, :self)
    end
  end

  describe "ammo requirement" do
    @ammo_bit 0x008000

    defp ammo_definition(requires_ammo?) do
      %Definition{
        id: 6,
        name: :sm_provoke,
        display_name: "Ammo Test",
        max_level: 10,
        target_type: :self,
        damage_type: :no_damage,
        sp_cost: List.duplicate(9, 10),
        require_ammo: if(requires_ammo?, do: [:arrow], else: []),
        ammo_qty: if(requires_ammo?, do: [1], else: [])
      }
    end

    defp ammo_game_state(inventory) do
      Map.merge(game_state(100, %{6 => 1}), %{
        inventory: inventory,
        pending_inventory_persist: []
      })
    end

    test "an ammo-requiring skill with no arrow equipped returns :no_ammo without running the behavior" do
      stub(Catalog, :by_id, fn 6 -> {:ok, ammo_definition(true)} end)
      reject(&SmProvoke.cast/4)

      assert {:error, :no_ammo} = Interpreter.cast(ammo_game_state(%{}), 6, 1, :self)
    end

    test "an ammo-requiring skill consumes exactly one arrow and records the inventory delta" do
      stub(Catalog, :by_id, fn 6 -> {:ok, ammo_definition(true)} end)
      stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)

      inventory = %{0 => %InventoryItem{nameid: 1750, amount: 30, equip: @ammo_bit}}

      assert {:ok, updated} = Interpreter.cast(ammo_game_state(inventory), 6, 1, :self)
      assert updated.inventory[0].amount == 29
      assert [{_before, _after, {:reduced, 0, 29}}] = updated.pending_inventory_persist
    end

    test "a skill without an ammo requirement consumes no arrow and records no delta" do
      stub(Catalog, :by_id, fn 6 -> {:ok, ammo_definition(false)} end)
      stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)

      inventory = %{0 => %InventoryItem{nameid: 1750, amount: 30, equip: @ammo_bit}}

      assert {:ok, updated} = Interpreter.cast(ammo_game_state(inventory), 6, 1, :self)
      assert updated.inventory[0].amount == 30
      assert updated.pending_inventory_persist == []
    end
  end

  describe "weapon requirement" do
    defp weapon_definition(require_weapon) do
      %Definition{
        id: 6,
        name: :sm_provoke,
        display_name: "Weapon Test",
        max_level: 10,
        target_type: :self,
        damage_type: :no_damage,
        sp_cost: List.duplicate(9, 10),
        require_weapon: require_weapon
      }
    end

    defp equipped_game_state(equipment) do
      gs = game_state(100, %{6 => 1})
      %{gs | stats: %{gs.stats | equipment: equipment}}
    end

    setup do
      stub(ItemManagement, :get_item_by_id, fn
        90_201 ->
          {:ok,
           %ItemDefinition{
             id: 90_201,
             aegis_name: "test_musical",
             name: "Test Musical",
             subtype: :musical,
             type: :weapon
           }}

        90_202 ->
          {:ok,
           %ItemDefinition{
             id: 90_202,
             aegis_name: "test_sword",
             name: "Test Sword",
             subtype: :one_handed_sword,
             type: :weapon
           }}
      end)

      :ok
    end

    test "an unrestricted skill casts without player equipment" do
      stub(Catalog, :by_id, fn 6 -> {:ok, weapon_definition([])} end)
      stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)

      assert {:ok, _} = Interpreter.cast(game_state(100, %{6 => 1}), 6, 1, :self)
    end

    test "a listed player weapon is allowed" do
      stub(Catalog, :by_id, fn 6 -> {:ok, weapon_definition([:musical])} end)
      stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)

      assert {:ok, _} =
               Interpreter.cast(
                 equipped_game_state(%Equipment{right_hand: 90_201}),
                 6,
                 1,
                 :self
               )
    end

    test "a missing player weapon is rejected" do
      stub(Catalog, :by_id, fn 6 -> {:ok, weapon_definition([:musical])} end)
      reject(&SmProvoke.cast/4)

      assert {:error, :wrong_weapon} =
               Interpreter.cast(equipped_game_state(%Equipment{}), 6, 1, :self)
    end

    test "ordinary preflight rejects mob casters without lifecycle adapters" do
      definition = %{weapon_definition([:musical]) | sp_cost: [:all]}
      stub(Catalog, :by_id, fn 6 -> {:ok, definition} end)

      caster =
        resurrection_mob()
        |> Map.merge(%{
          stats: %{
            current_state: %{hp: 100, sp: 100},
            progression: %{learned_skills: %{6 => 1}}
          },
          skill_cooldowns: %{},
          act_delay_until: 0
        })

      assert {:error, :unsupported_caster} = Interpreter.preflight_cast(caster, 6, 1, :self)
      refute Map.has_key?(caster.stats, :equipment)
    end

    test "a mismatched player weapon fails before cost validation, after a running cooldown" do
      stub(Catalog, :by_id, fn 6 -> {:ok, weapon_definition([:musical])} end)
      reject(&SmProvoke.cast/4)

      gs =
        put_in(
          equipped_game_state(%Equipment{right_hand: 90_202}),
          [Access.key!(:stats), Access.key!(:current_state), Access.key!(:sp)],
          0
        )

      assert {:error, :wrong_weapon} = Interpreter.cast(gs, 6, 1, :self)
      assert gs.stats.current_state.sp == 0

      cooling = %{gs | skill_cooldowns: %{6 => System.monotonic_time(:millisecond) + 60_000}}
      assert {:error, {:not_ok, :silent}} = Interpreter.cast(cooling, 6, 1, :self)
    end
  end

  # The restricted entry SA_AUTOSPELL's proc casts through (battle.cpp:7502-7526):
  # no cast time, no catalyst, SP fixed at 2/3 of the bolt's, aftercast delay
  # applied. MG_FIREBOLT (19) costs 12 SP at level 1 and delays 1400ms.
  describe "a completed failure through the restricted entries" do
    test "a status auto cast still pays its SP" do
      stub_spent_failure()

      assert {:failed, paid, :no_effect} =
               Interpreter.auto_cast(game_state(100, %{}), 29, 1, :self)

      assert paid.stats.current_state.sp == 94
    end

    test "an item cast still arms the skill's cooldown" do
      stub_spent_failure()

      assert {:failed, paced, :no_effect} =
               Interpreter.item_cast(game_state(100, %{}), 29, 1, :self)

      assert Map.has_key?(paced.skill_cooldowns, 29)
    end
  end

  defp stub_spent_failure do
    definition = %Definition{
      id: 29,
      name: :spent_failure,
      display_name: "Spent Failure",
      max_level: 1,
      target_type: :self,
      damage_type: :no_damage,
      sp_cost: [10],
      hp_cost: [15],
      cooldown: [1_000]
    }

    stub(Catalog, :by_id, fn 29 -> {:ok, definition} end)
    stub(Catalog, :active_module_for, fn :spent_failure -> {:ok, SpentFailureSkill} end)
  end

  describe "auto_cast/4" do
    setup do
      stub(Combat, :execute_magic_attack, fn _caster, target_id, _opts ->
        {:ok, {:mob, target_id}}
      end)

      :ok
    end

    test "charges two thirds of the bolt's SP, rounded down" do
      gs = game_state(100, %{})

      assert {:ok, updated} = Interpreter.auto_cast(gs, 19, 1, {:unit, 2001})
      assert updated.stats.current_state.sp == 92
    end

    test "the SP cost tracks the proc level, not the caster's" do
      gs = game_state(100, %{})

      assert {:ok, updated} = Interpreter.auto_cast(gs, 19, 10, {:unit, 2001})
      assert updated.stats.current_state.sp == 80
    end

    @tag game_mode: :renewal
    test "applies the bolt's aftercast delay" do
      gs = game_state(100, %{})
      before = System.monotonic_time(:millisecond)

      assert {:ok, updated} = Interpreter.auto_cast(gs, 19, 1, {:unit, 2001})
      assert updated.act_delay_until >= before + 1400
    end

    @tag game_mode: :pre_renewal
    test "applies the bolt's shorter classic aftercast delay" do
      gs = game_state(100, %{})
      before = System.monotonic_time(:millisecond)

      assert {:ok, updated} = Interpreter.auto_cast(gs, 19, 1, {:unit, 2001})
      assert updated.act_delay_until >= before + 1000
    end

    test "sets no cooldown of its own" do
      gs = game_state(100, %{})

      assert {:ok, updated} = Interpreter.auto_cast(gs, 19, 1, {:unit, 2001})
      assert updated.skill_cooldowns == %{}
    end

    # rAthena's `status_charge` simply fails and the whole proc is skipped: no
    # message, no delay, no cast.
    test "fizzles silently when SP is short, spending nothing and casting nothing" do
      reject(&Combat.execute_magic_attack/3)
      gs = game_state(7, %{})

      assert {:error, :insufficient_sp} = Interpreter.auto_cast(gs, 19, 1, {:unit, 2001})
    end

    test "exactly enough SP still procs" do
      gs = game_state(8, %{})

      assert {:ok, updated} = Interpreter.auto_cast(gs, 19, 1, {:unit, 2001})
      assert updated.stats.current_state.sp == 0
    end

    # The proc arms a bolt the caster learned, but rAthena re-checks nothing at
    # proc time - and neither do the act delay and cooldown that gate a real cast.
    test "runs while the caster is act-delayed and without a learned check" do
      gs = %{game_state(100, %{}) | act_delay_until: System.monotonic_time(:millisecond) + 10_000}

      assert {:ok, _} = Interpreter.auto_cast(gs, 19, 1, {:unit, 2001})
    end

    test "an unknown skill id is refused rather than cast" do
      assert {:error, :unknown_skill} =
               Interpreter.auto_cast(game_state(100, %{}), 999_999, 1, {:unit, 2001})
    end

    test "a level of zero is refused rather than read off the end of the cost table" do
      assert {:error, :invalid_level} =
               Interpreter.auto_cast(game_state(100, %{}), 19, 0, {:unit, 2001})
    end
  end

  describe "proc_cast/4" do
    setup do
      stub(Combat, :execute_magic_attack, fn _caster, target_id, _opts ->
        {:ok, {:mob, target_id}}
      end)

      :ok
    end

    test "waives the skill's SP at every level, unlike a status proc" do
      gs = game_state(100, %{})

      assert {:ok, updated} = Interpreter.proc_cast(gs, 19, 1, {:unit, 2001})
      assert updated.stats.current_state.sp == 100

      assert {:ok, updated} = Interpreter.proc_cast(gs, 19, 10, {:unit, 2001})
      assert updated.stats.current_state.sp == 100
    end

    test "fires with no SP at all: the waived requirement is not an affordability check" do
      gs = game_state(0, %{})

      assert {:ok, updated} = Interpreter.proc_cast(gs, 19, 1, {:unit, 2001})
      assert updated.stats.current_state.sp == 0
    end

    # WZ_METEOR carries a real cooldown, unlike the single-target bolts above.
    @tag game_mode: :renewal
    test "never arms the skill's cooldown, which only an ordinary cast's completion does" do
      :ets.insert(EtsTable.table_for(:map_cache), {"prontera", MapData.new("prontera", 20, 20)})
      stub(Combat, :resolve_target_position, fn 2001 -> {:ok, :mob, {14, 12, "prontera"}} end)
      stub(Combat, :execute_magic_splash, fn _caster, _center, _radius, _opts -> [] end)

      gs = game_state(100, %{})

      assert {:ok, updated} = Interpreter.proc_cast(gs, 83, 1, {:unit, 2001})
      assert updated.skill_cooldowns == %{}
    end

    test "Holy Light keeps its explicit SP requirement, spent up to the SP held" do
      assert {:ok, paid} = Interpreter.proc_cast(game_state(100, %{}), 156, 1, {:unit, 2001})
      assert paid.stats.current_state.sp == 85

      assert {:ok, drained} = Interpreter.proc_cast(game_state(9, %{}), 156, 1, {:unit, 2001})
      assert drained.stats.current_state.sp == 0
    end

    test "spends the skill's HP cost before the effect, up to the HP held" do
      stub(StatusInterpreter, :apply_status, fn :player, 1000, :sc_increaseagi, _ -> :ok end)

      assert {:ok, charged} = Interpreter.proc_cast(game_state(100, %{}), 29, 1, :self)
      assert charged.stats.current_state == %CurrentState{hp: 85, sp: 100}

      low = put_in(game_state(100, %{}).stats.current_state.hp, 10)
      assert {:ok, lethal} = Interpreter.proc_cast(low, 29, 1, :self)
      assert lethal.stats.current_state.hp == 0
    end

    test "an effect failing after the requirement was spent returns the charged caster" do
      definition = %Definition{
        id: 29,
        name: :paid_failure,
        display_name: "Paid Failure",
        max_level: 1,
        target_type: :self,
        sp_cost: [10],
        hp_cost: [15]
      }

      stub(Catalog, :by_id, fn 29 -> {:ok, definition} end)
      stub(Catalog, :active_module_for, fn :paid_failure -> {:ok, FailingSkill} end)

      assert {:error, :no_effect, charged} =
               Interpreter.proc_cast(game_state(100, %{}), 29, 1, :self)

      assert charged.stats.current_state == %CurrentState{hp: 85, sp: 100}
    end

    test "an effect that failed after its requirement keeps the completed failure" do
      stub_spent_failure()

      assert {:failed, charged, :no_effect} =
               Interpreter.proc_cast(game_state(100, %{}), 29, 1, :self)

      assert charged.stats.current_state == %CurrentState{hp: 85, sp: 100}
    end

    test "a failing effect that spent nothing is a plain error" do
      definition = %Definition{
        id: 29,
        name: :paid_failure,
        display_name: "Paid Failure",
        max_level: 1,
        target_type: :self,
        sp_cost: [10]
      }

      stub(Catalog, :by_id, fn 29 -> {:ok, definition} end)
      stub(Catalog, :active_module_for, fn :paid_failure -> {:ok, FailingSkill} end)

      assert {:error, :no_effect} = Interpreter.proc_cast(game_state(100, %{}), 29, 1, :self)
    end

    @tag game_mode: :renewal
    test "applies the skill's aftercast delay" do
      gs = game_state(100, %{})
      before = System.monotonic_time(:millisecond)

      assert {:ok, updated} = Interpreter.proc_cast(gs, 19, 1, {:unit, 2001})
      assert updated.act_delay_until >= before + 1400
    end

    @tag game_mode: :pre_renewal
    test "applies the skill's shorter classic aftercast delay" do
      gs = game_state(100, %{})
      before = System.monotonic_time(:millisecond)

      assert {:ok, updated} = Interpreter.proc_cast(gs, 19, 1, {:unit, 2001})
      assert updated.act_delay_until >= before + 1000
    end

    test "an on-skill proc arms no after-cast delay, even when its effect fails" do
      gs = game_state(100, %{})

      assert {:ok, updated} = Interpreter.proc_cast(gs, 19, 1, {:unit, 2001}, act_delay?: false)
      assert updated.act_delay_until == gs.act_delay_until

      stub(Combat, :execute_magic_attack, fn _caster, _target_id, _opts ->
        {:error, :target_not_found}
      end)

      assert {:error, :target_not_found} =
               Interpreter.proc_cast(gs, 19, 1, {:unit, 2001}, act_delay?: false)
    end

    test "needs no learned level and ignores the caster's act delay" do
      gs = %{game_state(100, %{}) | act_delay_until: System.monotonic_time(:millisecond) + 10_000}

      assert {:ok, _} = Interpreter.proc_cast(gs, 19, 1, {:unit, 2001})
    end

    test "never shortens an act delay already armed" do
      until = System.monotonic_time(:millisecond) + 10_000
      gs = %{game_state(100, %{}) | act_delay_until: until}

      assert {:ok, updated} = Interpreter.proc_cast(gs, 19, 1, {:unit, 2001})
      assert updated.act_delay_until == until
    end

    @tag game_mode: :renewal
    test "a failing effect still arms the after-cast delay and returns the changed caster" do
      stub(Combat, :execute_magic_attack, fn _caster, _target_id, _opts ->
        {:error, :target_not_found}
      end)

      before = System.monotonic_time(:millisecond)
      gs = game_state(100, %{})

      assert {:error, :target_not_found, delayed} =
               Interpreter.proc_cast(gs, 19, 1, {:unit, 2001})

      assert delayed.act_delay_until >= before + 1400
    end

    test "an unknown skill id and a zero level are both refused" do
      assert {:error, :unknown_skill} =
               Interpreter.proc_cast(game_state(100, %{}), 999_999, 1, {:unit, 2001})

      assert {:error, :invalid_level} =
               Interpreter.proc_cast(game_state(100, %{}), 19, 0, {:unit, 2001})
    end
  end

  describe "costs paid before the effect" do
    setup do
      definition = PfHpconversion.definition()
      stub(Catalog, :by_id, fn 373 -> {:ok, definition} end)
      stub(Catalog, :active_module_for, fn :pf_hpconversion -> {:ok, PfHpconversion} end)
      :ok
    end

    # Indulge: 10% of max HP (100) is 10 HP, regained as 10 SP per level.
    test "an ordinary cast spends the SP before the effect, which works on the paid pool" do
      assert {:ok, cast} = Interpreter.cast(game_state(10, %{373 => 3}), 373, 3, :self)
      assert cast.stats.current_state == %CurrentState{hp: 90, sp: 37}
    end

    test "a kept-requirement item cast spends the SP the same way" do
      assert {:ok, cast} =
               Interpreter.complete_item_cast(game_state(10, %{}), 373, 3, :self, true)

      assert cast.stats.current_state == %CurrentState{hp: 90, sp: 37}
    end

    test "an unconditional item cast and an equipment proc spend no SP" do
      assert {:ok, item} = Interpreter.item_cast(game_state(10, %{}), 373, 3, :self)
      assert item.stats.current_state == %CurrentState{hp: 90, sp: 40}

      assert {:ok, proc} = Interpreter.proc_cast(game_state(10, %{}), 373, 3, :self)
      assert proc.stats.current_state == %CurrentState{hp: 90, sp: 40}
    end
  end

  describe "check_proc_usable/3" do
    test "passes an off-cooldown skill on an ordinary map without charging or casting" do
      reject(&Combat.execute_magic_attack/3)
      assert :ok = Interpreter.check_proc_usable(game_state(0, %{}), 19, nil)
    end

    test "refuses an unknown or cooling skill" do
      assert {:error, :unknown_skill} =
               Interpreter.check_proc_usable(game_state(100, %{}), 999_999, nil)

      cooling = %{
        game_state(100, %{})
        | skill_cooldowns: %{19 => System.monotonic_time(:millisecond) + 10_000}
      }

      assert {:error, {:not_ok, :silent}} = Interpreter.check_proc_usable(cooling, 19, nil)

      assert {:error, {:not_ok, {:fail, :skill_interval}}} =
               Interpreter.check_proc_usable(%{cooling | show_delay: true}, 19, nil)
    end

    test "refuses a skill the wearer's map restricts, with the area notice" do
      :ok = MapFlags.set_runtime("prontera", :gvg, true)
      on_exit(fn -> :ok = MapFlags.clear_runtime("prontera", :gvg) end)

      assert {:error, {:not_ok, {:notice, :SYSTEM_NOTICE_ID_IMPOSSIBLE_SKILL_AREA}}} =
               Interpreter.check_proc_usable(game_state(100, %{}), 87, nil)
    end

    test "sets and resets the wearer's autocast flag, clearing an enclosing one" do
      scope = %{invocation: :auto, autocast_flag?: true}

      Origin.with_skill(:sm_bash, {:player, 1000}, scope, fn ->
        assert :ok = Interpreter.check_proc_usable(game_state(100, %{}), 19, nil)
        refute Origin.autocast?({:player, 1000})
      end)
    end
  end

  # rAthena switches on `skill_get_casttype` and sends a ground bolt to the
  # victim's cell via `skill_castend_pos2` (battle.cpp:7508-7510).
  describe "auto_cast/4 with a ground bolt" do
    test "casts WZ_HEAVENDRIVE at the victim's cell" do
      stub(Combat, :resolve_target_position, fn 2001 -> {:ok, :mob, {14, 12, "prontera"}} end)

      test_pid = self()

      stub(Combat, :execute_magic_splash, fn _caster, center, _radius, _opts ->
        send(test_pid, {:splash_at, center})
        []
      end)

      assert {:ok, _} = Interpreter.auto_cast(game_state(100, %{}), 91, 1, {:unit, 2001})
      assert_received {:splash_at, {14, 12}}
    end

    test "fizzles when the victim's position cannot be resolved" do
      stub(Combat, :resolve_target_position, fn 2001 -> {:error, :target_not_found} end)

      assert {:error, :target_not_found} =
               Interpreter.auto_cast(game_state(100, %{}), 91, 1, {:unit, 2001})
    end
  end

  # An item-triggered cast pays with the item: it bypasses every requirement a
  # player cast earns (learned level, SP, zeny, catalysts, ammo, act delay) and
  # charges none of them, while still arming the skill's own pacing.
  describe "item_cast/4" do
    @gem_id 716

    defp item_definition(overrides \\ %{}) do
      Map.merge(
        %Definition{
          id: 6,
          name: :sm_provoke,
          display_name: "Item Cast Test",
          max_level: 10,
          target_type: :self,
          damage_type: :no_damage,
          sp_cost: List.duplicate(9, 10),
          zeny_cost: List.duplicate(100, 10),
          item_cost: [%{id: @gem_id, amount: 1}],
          require_ammo: [:arrow],
          ammo_qty: [1],
          after_cast_delay: List.duplicate(700, 10),
          cooldown: List.duplicate(3000, 10)
        },
        overrides
      )
    end

    defp item_game_state do
      Map.merge(game_state(100, %{}), %{
        zeny: 0,
        inventory: %{0 => %InventoryItem{nameid: @gem_id, amount: 3, equip: 0}},
        pending_inventory_persist: []
      })
    end

    setup do
      stub(Catalog, :by_id, fn
        6 -> {:ok, item_definition()}
        other -> call_original(Catalog, :by_id, [other])
      end)

      stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)
      :ok
    end

    test "rejects a non-player caster" do
      assert {:error, :unsupported_caster} =
               Interpreter.item_cast(build(:homunculus_state), 6, 1, :self)
    end

    test "casts a skill the player never learned" do
      assert {:ok, _updated} = Interpreter.item_cast(item_game_state(), 6, 1, :self)
    end

    test "a unit target on another map fails before the item is claimed" do
      definition = item_definition(%{target_type: :target_enemy, range: 9})
      stub(Catalog, :by_id, fn 6 -> {:ok, definition} end)
      stub(Combat, :resolve_target_position, fn 2_000 -> {:ok, :mob, {14, 10, "geffen"}} end)

      assert {:error, :different_map} =
               Interpreter.begin_item_cast(
                 item_game_state(),
                 6,
                 1,
                 {:unit, 2_000},
                 &claim_probe/1,
                 false
               )

      refute_received :item_claimed
    end

    test "an out-of-range target is refused after the item is claimed" do
      definition = item_definition(%{target_type: :ground, range: 3})
      stub(Catalog, :by_id, fn 6 -> {:ok, definition} end)

      assert {:error, :out_of_range, _claimed, :after_start} =
               Interpreter.begin_item_cast(
                 item_game_state(),
                 6,
                 1,
                 {:ground, 50, 50},
                 &claim_probe/1,
                 false
               )

      assert_received :item_claimed
      refute_received :item_claimed
    end

    test "a walking caster's out-of-range item cast is not remembered for a retry" do
      definition = item_definition(%{target_type: :ground, range: 3})
      stub(Catalog, :by_id, fn 6 -> {:ok, definition} end)
      walking = %{item_game_state() | movement_state: :moving}

      assert {:error, :out_of_range, _claimed, :after_start} =
               Interpreter.begin_item_cast(
                 walking,
                 6,
                 1,
                 {:ground, 50, 50},
                 &claim_probe/1,
                 false
               )
    end

    test "a plain item cast passes the weight limit a keep_requirement cast refuses" do
      stub(ItemManagement, :get_item_by_id, fn @gem_id -> {:ok, %{weight: 100_000}} end)

      progression = %{
        item_game_state().stats.progression
        | job_id: 0,
          job_level: 1,
          base_level: 1
      }

      heavy = put_in(item_game_state().stats.progression, progression)

      assert {:ok, _updated} = Interpreter.item_cast(heavy, 6, 1, :self)

      assert {:error, :overweight, _claimed, :after_start} =
               Interpreter.begin_item_cast(heavy, 6, 1, :self, &claim_probe/1, true)
    end

    test "skilluse_check runs before the item is claimed" do
      stub_item_stage_module()
      Process.put(:item_skilluse_check_result, {:error, :to_target})

      assert {:error, :to_target} =
               Interpreter.begin_item_cast(
                 item_game_state(),
                 6,
                 1,
                 :self,
                 &claim_probe/1,
                 false
               )

      assert_received :item_skilluse_check
      refute_received :item_claimed
      refute_received :item_after_range_check
    end

    test "after_range_check runs once the target is in range, after the item claim" do
      stub_item_stage_module()
      Process.put(:item_after_range_check_result, {:error, :target_alive})

      assert {:error, :target_alive, _claimed, :after_start} =
               Interpreter.begin_item_cast(
                 item_game_state(),
                 6,
                 1,
                 :self,
                 &claim_probe/1,
                 false
               )

      assert_received :item_claimed
      assert_received :item_after_range_check
    end

    test "a keep_requirement item cast runs the skill's cast-begin rows after the claim" do
      stub_item_stage_module()
      Process.put(:item_begin_attempt_result, {:error, :not_casting})

      assert {:error, :not_casting, _claimed, :after_start} =
               Interpreter.begin_item_cast(
                 item_game_state(),
                 6,
                 1,
                 :self,
                 &claim_probe/1,
                 true
               )

      assert_received :item_claimed
      assert_received :item_begin_attempt
    end

    test "the behavior's validate/4 is a cast-end check, not a cast-begin one" do
      stub_item_stage_module()
      stub(Catalog, :by_id, fn 6 -> {:ok, timed_item_definition()} end)

      assert {:casting, _caster, %{origin: :item}} =
               Interpreter.begin_item_cast(
                 item_game_state(),
                 6,
                 1,
                 :self,
                 &claim_probe/1,
                 false
               )

      assert_received :item_claimed
      refute_received :item_validate
    end

    test "an item that can no longer be claimed fails before the cast is timed" do
      stub(Catalog, :by_id, fn 6 -> {:ok, timed_item_definition()} end)

      stub(Catalog, :active_module_for, fn
        :item_cast_stage -> {:ok, ItemCastStageSkill}
        name -> call_original(Catalog, :active_module_for, [name])
      end)

      assert {:error, :missing_item} =
               Interpreter.begin_item_cast(
                 item_game_state(),
                 6,
                 1,
                 :self,
                 fn _state -> {:error, :missing_item} end,
                 false
               )
    end

    defp timed_item_definition do
      item_definition(%{
        name: :item_cast_stage,
        cast_time: List.duplicate(500, 10),
        fixed_cast_time: List.duplicate(0, 10)
      })
    end

    defp stub_item_stage_module do
      stub(Catalog, :by_id, fn 6 -> {:ok, item_definition(%{name: :item_cast_stage})} end)

      stub(Catalog, :active_module_for, fn
        :item_cast_stage -> {:ok, ItemCastStageSkill}
        name -> call_original(Catalog, :active_module_for, [name])
      end)
    end

    defp claim_probe(state) do
      send(self(), :item_claimed)
      {:ok, state}
    end

    test "keep_requirement charges the skill's own SP after the delayed item claim" do
      definition =
        item_definition(%{zeny_cost: [], item_cost: [], require_ammo: [], ammo_qty: []})

      stub(Catalog, :by_id, fn 6 -> {:ok, definition} end)
      test_pid = self()

      claim = fn caster ->
        send(test_pid, :item_claimed)
        {:ok, caster}
      end

      low = put_in(item_game_state().stats.current_state.sp, 8)

      assert {:error, :insufficient_sp, _state, :after_start} =
               Interpreter.begin_item_cast(low, 6, 1, :self, claim, true)

      assert_received :item_claimed

      assert {:instant, charged} =
               Interpreter.begin_item_cast(item_game_state(), 6, 1, :self, claim, true)

      assert_received :item_claimed
      assert charged.stats.current_state.sp == 91
    end

    test "charges no SP" do
      assert {:ok, updated} = Interpreter.item_cast(item_game_state(), 6, 1, :self)
      assert updated.stats.current_state.sp == 100
    end

    test "charges no zeny even with none to spend" do
      assert {:ok, updated} = Interpreter.item_cast(item_game_state(), 6, 1, :self)
      assert updated.zeny == 0
    end

    test "consumes no catalyst and stages no inventory delta" do
      assert {:ok, updated} = Interpreter.item_cast(item_game_state(), 6, 1, :self)
      assert %{0 => %InventoryItem{amount: 3}} = updated.inventory
      assert updated.pending_inventory_persist == []
    end

    test "casts without the catalyst in the inventory at all" do
      gs = %{item_game_state() | inventory: %{}}

      assert {:ok, _updated} = Interpreter.item_cast(gs, 6, 1, :self)
    end

    test "casts with no arrow equipped despite the ammo requirement, and consumes none" do
      gs = %{item_game_state() | inventory: %{}}

      assert {:ok, updated} = Interpreter.item_cast(gs, 6, 1, :self)
      assert updated.pending_inventory_persist == []
    end

    test "casts while the player is act-delayed" do
      gs = %{item_game_state() | act_delay_until: System.monotonic_time(:millisecond) + 10_000}

      assert {:ok, _updated} = Interpreter.item_cast(gs, 6, 1, :self)
    end

    test "is refused while the skill is on cooldown" do
      gs = %{
        item_game_state()
        | skill_cooldowns: %{6 => System.monotonic_time(:millisecond) + 5000}
      }

      assert {:error, {:not_ok, :silent}} = Interpreter.item_cast(gs, 6, 1, :self)
    end

    test "arms the skill's cooldown and aftercast delay" do
      before = System.monotonic_time(:millisecond)

      assert {:ok, updated} = Interpreter.item_cast(item_game_state(), 6, 1, :self)
      assert updated.skill_cooldowns[6] >= before + 3000
      assert updated.act_delay_until >= before + 700
    end

    test "a cooldown-free item skill reads effective stats without charging resources" do
      stub(Catalog, :by_id, fn 6 ->
        {:ok, item_definition(%{cooldown: [], after_cast_delay: []})}
      end)

      gs = item_game_state()

      assert {:ok, updated} = Interpreter.item_cast(gs, 6, 1, :self)
      assert updated.skill_cooldowns == %{}
      assert updated.stats.current_state.sp == gs.stats.current_state.sp
      assert updated.act_delay_until == gs.act_delay_until
    end

    test "still refuses an unknown skill" do
      assert {:error, :unknown_skill} =
               Interpreter.item_cast(item_game_state(), 999_999, 1, :self)
    end

    test "retains an item-authorized level above max while ordinary casts reject it" do
      definition =
        item_definition(%{
          cooldown: List.duplicate(3000, 11),
          after_cast_delay: List.duplicate(700, 11)
        })

      stub(Catalog, :by_id, fn 6 -> {:ok, definition} end)

      expect(SmProvoke, :cast, fn caster, :self, 11, %{max_level: 10} ->
        {:ok, caster}
      end)

      assert {:ok, _updated} = Interpreter.item_cast(item_game_state(), 6, 11, :self)
      assert {:error, :invalid_level} = Interpreter.preflight_skill(item_game_state(), 6, 11)
    end

    test "still refuses a level of zero" do
      assert {:error, :invalid_level} = Interpreter.item_cast(item_game_state(), 6, 0, :self)
    end

    test "still refuses a passive skill" do
      stub(Catalog, :by_id, fn 6 -> {:ok, item_definition(%{target_type: :passive})} end)

      assert {:error, :passive_skill} = Interpreter.item_cast(item_game_state(), 6, 1, :self)
    end

    test "still honours the behavior module's own validate/4" do
      stub(Catalog, :by_id, fn 6 -> {:ok, item_definition()} end)
      stub(SmProvoke, :validate, fn _gs, _target, _level, _definition -> {:error, :nope} end)
      reject(&SmProvoke.cast/4)

      assert {:error, :nope} = Interpreter.item_cast(item_game_state(), 6, 1, :self)
    end
  end

  # rAthena's `unitskilluseid`: a script (an Emergency or Protection Scroll)
  # starts a real cast of a skill the player need not have learned.
  describe "script casts" do
    defp script_definition(overrides \\ %{}) do
      Map.merge(
        %Definition{
          id: 6,
          name: :script_cast,
          display_name: "Script Cast",
          max_level: 5,
          target_type: :self,
          damage_type: :no_damage,
          sp_cost: List.duplicate(7, 5),
          cast_time: List.duplicate(500, 5),
          fixed_cast_time: List.duplicate(0, 5),
          after_cast_delay: List.duplicate(200, 5)
        },
        overrides
      )
    end

    setup do
      stub(Catalog, :by_id, fn
        6 -> {:ok, script_definition()}
        other -> call_original(Catalog, :by_id, [other])
      end)

      stub(Catalog, :active_module_for, fn :script_cast -> {:ok, ItemCastStageSkill} end)
      :ok
    end

    test "begins without a learned rank and tags the cast for its completion" do
      assert {:casting, _caster, %{origin: :script, total: _total}} =
               Interpreter.begin_cast(game_state(100, %{}), 6, 1, :self,
                 learned?: false,
                 origin: :script
               )
    end

    test "the ordinary begin still requires the learned rank" do
      assert {:error, :skill_not_learned} =
               Interpreter.begin_cast(game_state(100, %{}), 6, 1, :self)
    end

    test "completes a script cast of a skill the player never learned" do
      assert {:ok, caster} = Interpreter.complete_script_cast(game_state(100, %{}), 6, 1, :self)
      assert caster.stats.current_state.sp == 93
    end
  end

  describe "Encore replay seam" do
    @replay_definition %Definition{
      id: 319,
      name: :cost_skill,
      display_name: "Replay Skill",
      max_level: 3,
      target_type: :self,
      sp_cost: [0, 0, 0],
      cast_time: [100, 200, 300],
      fixed_cast_time: [10, 20, 30],
      cooldown: [5_000, 6_000, 7_000]
    }

    test "all entry points reject a remembered id outside the five-skill allowlist" do
      memory = %{skill_id: 318, level: 1}
      reject(&Catalog.by_id/1)

      assert {:error, :skill_not_replayable} =
               Interpreter.encore_replay_preflight(game_state(100, %{}), memory, :self)

      assert {:error, :skill_not_replayable} =
               Interpreter.encore_replay_timing(game_state(100, %{}), memory, :self)

      assert {:error, :skill_not_replayable} =
               Interpreter.complete_encore_replay(game_state(100, %{}), memory, :self)
    end

    test "preflight accepts a remembered ensemble" do
      skill_id = EnsembleSkill.definition().id
      {:ok, bard_job_id} = AvailableJobs.job_name_to_id(:bard)
      {:ok, dancer_job_id} = AvailableJobs.job_name_to_id(:dancer)

      caster = game_state(100, %{skill_id => 1})
      caster = put_in(caster.stats.progression.job_id, bard_job_id)
      caster = %{caster | party_id: 1}

      partner = game_state(100, %{skill_id => 1})
      partner = put_in(partner.stats.progression.job_id, dancer_job_id)
      partner = put_in(partner.stats.equipment.right_hand, 1960)
      partner = %{partner | character_id: 1001, party_id: 1, x: 11}

      :ok =
        UnitRegistry.register_unit(:player, partner.character_id, PlayerState, partner, self())

      :ok = SpatialIndex.add_player(partner.character_id, partner.x, partner.y, partner.map_name)

      assert :ok =
               Interpreter.encore_replay_preflight(
                 caster,
                 %{skill_id: skill_id, level: 1},
                 :self
               )
    end

    test "preflight and timing use the remembered current definition and level" do
      stub(Catalog, :by_id, fn 319 -> {:ok, @replay_definition} end)
      stub(Catalog, :active_module_for, fn :cost_skill -> {:ok, StaticCostSkill} end)
      state = game_state(100, %{319 => 2})
      memory = %{skill_id: 319, level: 2}

      assert :ok = Interpreter.encore_replay_preflight(state, memory, :self)

      assert {:ok, %{cast_time: 200, fixed_cast_time: 20}} =
               Interpreter.encore_replay_timing(state, memory, :self)
    end

    test "completion invokes one validated effect and writes only the original cooldown" do
      stub(Catalog, :by_id, fn 319 -> {:ok, @replay_definition} end)
      stub(Catalog, :active_module_for, fn :cost_skill -> {:ok, StaticCostSkill} end)
      state = game_state(100, %{319 => 2})

      assert {:ok, updated} =
               Interpreter.complete_encore_replay(state, %{skill_id: 319, level: 2}, :self)

      assert_received {:cost_skill_sp, 100}
      assert updated.stats.current_state.sp == 100
      assert Map.keys(updated.skill_cooldowns) == [319]
    end

    test "completion revalidates the module before effect or cooldown" do
      stub(Catalog, :by_id, fn 319 -> {:ok, @replay_definition} end)
      stub(Catalog, :active_module_for, fn :cost_skill -> {:ok, CompletionValidationSkill} end)
      Process.put(:interpreter_test_allow_cast?, true)
      state = game_state(100, %{319 => 2})
      memory = %{skill_id: 319, level: 2}

      assert :ok = Interpreter.encore_replay_preflight(state, memory, :self)

      Process.put(:interpreter_test_allow_cast?, false)

      assert {:error, :requirements_changed} =
               Interpreter.complete_encore_replay(state, memory, :self)

      refute_received :completion_validation_effect
      assert state.skill_cooldowns == %{}
    end
  end

  describe "guild skills" do
    setup do
      stub(MapFlags, :get, fn
        "prontera", :gvg_castle -> true
        _map, _flag -> false
      end)

      stub(MapFlags, :gvg2?, fn map_name -> map_name == "prontera" end)

      guild = %GuildState{
        guild_id: 7,
        name: "G",
        master_char_id: 1000,
        learned_skills: %{10_010 => 1, 10_013 => 1}
      }

      stub(GuildManager, :get, fn 7 -> {:ok, guild} end)
      :ok
    end

    defp guild_master(equipment \\ %{}), do: %{game_state(10, %{}, equipment) | guild_id: 7}

    @tag game_mode: :renewal
    test "renewal Battle Orders ends on its plain cooldown, replacing the equipment-shortened one" do
      before = System.monotonic_time(:millisecond)

      assert {:ok, cast} =
               Interpreter.cast(
                 guild_master(%{{:skill_cooldown, 10_010} => -60_000}),
                 10_010,
                 1,
                 :self
               )

      expires_at = cast.skill_cooldowns[10_010]
      assert expires_at >= before + 180_000
      assert expires_at <= System.monotonic_time(:millisecond) + 180_000
    end

    @tag game_mode: :pre_renewal
    test "pre-renewal Battle Orders costs 1 SP and blocks the four guild skills for 300s" do
      before = System.monotonic_time(:millisecond)

      assert {:ok, cast} = Interpreter.cast(guild_master(), 10_010, 1, :self)

      assert cast.stats.current_state.sp == 9
      assert cast.skill_cooldowns |> Map.keys() |> Enum.sort() == [10_010, 10_011, 10_012, 10_013]
      assert Enum.all?(Map.values(cast.skill_cooldowns), &(&1 >= before + 300_000))
    end

    test "Urgent Call off GvG ground fails before anything is spent" do
      master = %{guild_master() | map_name: "geffen"}

      assert {:error, {:not_ok, {:fail, :failed}}} =
               Interpreter.begin_cast(master, 10_013, 1, :self)
    end

    @tag game_mode: :pre_renewal
    test "pre-renewal Urgent Call casts twice as long with Leap" do
      leaper = put_in(guild_master().stats.progression.learned_skills, %{426 => 1})

      assert {:casting, _caster, %{total: 5_000}} =
               Interpreter.begin_cast(guild_master(), 10_013, 1, :self)

      assert {:casting, _caster, %{total: 10_000}} =
               Interpreter.begin_cast(leaper, 10_013, 1, :self)
    end
  end

  describe "a player's cast-begin order" do
    test "a unit target gone from the map is refused silently before any requirement" do
      stub(Catalog, :by_id, fn 6 -> {:ok, unit_definition(:target_enemy, 9)} end)

      assert {:error, :target_not_found} =
               Interpreter.preflight_cast(game_state(0, %{6 => 1}), 6, 1, {:unit, 9_999})
    end

    test "a unit target on another map is refused silently before any requirement" do
      stub(Catalog, :by_id, fn 6 -> {:ok, unit_definition(:target_enemy, 9)} end)
      :ok = SpatialIndex.add_unit(:player, 2_000, 11, 10, "geffen")

      assert {:error, :different_map} =
               Interpreter.preflight_cast(game_state(0, %{6 => 1}), 6, 1, {:unit, 2_000})
    end

    test "a skill that may not target its user refuses the player silently" do
      stub(Catalog, :by_id, fn 6 ->
        {:ok, %{unit_definition(:target_ally, 9) | no_target_self: true}}
      end)

      gs = game_state(0, %{6 => 1})

      assert {:error, :no_target_self} = Interpreter.preflight_cast(gs, 6, 1, :self)
      assert {:error, :no_target_self} = Interpreter.preflight_cast(gs, 6, 1, {:unit, 1000})
    end

    test "a chat room member's cast is refused silently before the weight limit" do
      gs = %{game_state(0, %{6 => 1}) | waiting_room: 5}
      stub(Catalog, :by_id, fn 6 -> {:ok, unit_definition(:self, 9)} end)

      assert {:error, :in_chat_room} = Interpreter.preflight_cast(gs, 6, 1, :self)
    end

    test "too few spirit spheres report how many the skill needs" do
      assert {:error, {:spirits, 5}} =
               Interpreter.preflight_cast(game_state(100, %{270 => 5}), 270, 5, :self)
    end

    test "a target the skill does not suit starts the cast and fails when it ends" do
      stub(Catalog, :by_id, fn 6 ->
        {:ok, %{unit_definition(:target_enemy, 9) | cast_time: List.duplicate(1_000, 10)}}
      end)

      register_player(2_000)
      gs = game_state(100, %{6 => 1})

      assert {:casting, caster, _info} = Interpreter.begin_cast(gs, 6, 1, {:unit, 2_000})
      assert {:error, :invalid_target} = Interpreter.complete_cast(caster, 6, 1, {:unit, 2_000})
    end

    test "a combo with the attack's reach skips the range, but not the walking step rule" do
      stub(Catalog, :by_id, fn 6 -> {:ok, unit_definition(:target_enemy, 1)} end)
      :ok = SpatialIndex.add_unit(:player, 2_000, 18, 10, "prontera")
      gs = game_state(100, %{6 => 1})

      assert {:error, :out_of_range} = Interpreter.preflight_cast(gs, 6, 1, {:unit, 2_000})
      assert :in_range = Interpreter.walking_attempt(gs, 6, 1, {:unit, 2_000}, attack_reach: true)

      walking = %{gs | movement_state: :moving}

      assert {:step, _caster} =
               Interpreter.walking_attempt(walking, 6, 1, {:unit, 2_000}, attack_reach: true)
    end

    test "a cast that begins ends the caster's attack; a refused one keeps it" do
      stub(Catalog, :by_id, fn 6 ->
        {:ok, %{unit_definition(:target_enemy, 9) | cast_time: List.duplicate(1_000, 10)}}
      end)

      register_player(2_000)
      swing = Process.send_after(self(), :swing, 60_000)

      attacking = %{
        game_state(100, %{6 => 1})
        | action_state: :attacking,
          combat_target_id: 2_000,
          continuous_attack_timer: swing
      }

      assert {:error, :insufficient_sp} =
               Interpreter.begin_cast(
                 %{attacking | stats: game_state(0, %{6 => 1}).stats},
                 6,
                 1,
                 {:unit, 2_000}
               )

      assert is_integer(Process.read_timer(swing))

      assert {:casting, caster, _info} = Interpreter.begin_cast(attacking, 6, 1, {:unit, 2_000})
      assert caster.action_state == :idle
      assert caster.combat_target_id == nil
      assert Process.read_timer(swing) == false
    end

    test "an instant cast failing at its cast end has already ended the attack" do
      stub(Catalog, :by_id, fn 6 -> {:ok, unit_definition(:target_enemy, 9)} end)
      register_player(2_000)

      attacking = %{
        game_state(100, %{6 => 1})
        | action_state: :attacking,
          combat_target_id: 2_000
      }

      assert {:error, :invalid_target, caster} =
               Interpreter.begin_cast(attacking, 6, 1, {:unit, 2_000})

      assert caster.action_state == :idle
      assert caster.combat_target_id == nil
    end

    test "a combo with the attack's reach keeps the attack, timed or not" do
      register_player(2_000)

      attacking = %{
        game_state(100, %{6 => 1})
        | action_state: :attacking,
          combat_target_id: 2_000
      }

      stub(Catalog, :by_id, fn 6 -> {:ok, unit_definition(:target_enemy, 9)} end)

      assert {:error, :invalid_target} =
               Interpreter.begin_cast(attacking, 6, 1, {:unit, 2_000}, attack_reach: true)

      stub(Catalog, :by_id, fn 6 ->
        {:ok, %{unit_definition(:target_enemy, 9) | cast_time: List.duplicate(1_000, 10)}}
      end)

      assert {:casting, caster, _info} =
               Interpreter.begin_cast(attacking, 6, 1, {:unit, 2_000}, attack_reach: true)

      assert caster.action_state == :attacking
      assert caster.combat_target_id == 2_000
    end

    test "a support skill on another player's homunculus is refused silently" do
      stub(Combat, :resolve_combatant, fn :player, 1000 -> {:ok, :caster} end)
      stub(Combat, :resolve_combatant, fn {:homunculus, 77} -> {:ok, :homunculus} end)

      stub(Combat, :resolve_target_position, fn {:homunculus, 77} ->
        {:ok, :homunculus, {11, 10, "prontera"}}
      end)

      stub(Targeting, :direct_support?, fn :caster, :homunculus -> false end)
      gs = game_state(100, %{73 => 1})

      assert {:error, :target_restricted} =
               Interpreter.preflight_cast(gs, 73, 1, {:unit, {:homunculus, 77}})

      stub(Targeting, :direct_support?, fn :caster, :homunculus -> true end)

      refute match?(
               {:error, :target_restricted},
               Interpreter.preflight_cast(gs, 73, 1, {:unit, {:homunculus, 77}})
             )
    end

    test "ending an active toggle skips the rest of its cast-begin conditions and its SP" do
      gs = game_state(0, %{135 => 1})

      assert {:error, :impassable_neighbor_required} =
               Interpreter.preflight_cast(gs, 135, 1, :self)

      stub(StatusStorage, :has_status?, fn
        :player, 1000, :sc_cloaking -> true
        _type, _id, _status -> false
      end)

      assert :ok = Interpreter.preflight_cast(gs, 135, 1, :self)
    end
  end
end
