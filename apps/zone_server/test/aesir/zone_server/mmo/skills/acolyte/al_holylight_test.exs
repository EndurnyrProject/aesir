defmodule Aesir.ZoneServer.Mmo.Skills.Acolyte.AlHolylightTest do
  use ExUnit.Case, async: true
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  import Mimic

  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AlHolylight
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  @target_id 2000

  defp caster, do: %PlayerState{character_id: 1000}

  defp definition do
    {:ok, definition} = Catalog.by_name(:al_holylight)
    definition
  end

  describe "metadata" do
    @tag game_mode: :renewal
    test "matches the rAthena renewal table" do
      definition = definition()

      assert definition.max_level == 1
      assert definition.target_type == :target_enemy
      assert definition.damage_type == :damage
      assert definition.damage_kind == :magic
      assert definition.element == :holy
      assert definition.range == 9
      assert definition.cast_time == [800]
      assert definition.fixed_cast_time == [200]
      assert definition.sp_cost == [15]
    end

    @tag game_mode: :pre_renewal
    test "carries the classic two-second cast with no fixed component" do
      definition = definition()

      assert definition.element == :holy
      assert definition.range == 9
      assert definition.cast_time == [2_000]
      assert definition.fixed_cast_time == []
      assert definition.sp_cost == [15]
    end
  end

  describe "with the Priest link" do
    setup :setup_ets_tables

    setup do
      :ets.insert(EtsTable.table_for(:map_cache), {"prontera", MapData.new("prontera", 400, 400)})

      mob = build(:mob_state, instance_id: System.unique_integer([:positive]), x: 151, y: 150)
      :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
      :ok = SpatialIndex.add_unit(:mob, mob.instance_id, mob.x, mob.y, mob.map_name)

      stub(Combat, :execute_magic_attack, fn _caster, target_id, opts ->
        assert opts[:skill_ratio] == 625
        {:ok, {:mob, target_id}}
      end)

      %{target: {:unit, mob.instance_id}}
    end

    test "requires the ordinary SP but pays up to five times as much", %{target: target} do
      assert {:error, :insufficient_sp} = Interpreter.cast(linked_priest(14), 156, 1, target)

      assert {:ok, %{stats: %{current_state: %{sp: 0}}}} =
               Interpreter.cast(linked_priest(40), 156, 1, target)

      assert {:ok, %{stats: %{current_state: %{sp: 125}}}} =
               Interpreter.cast(linked_priest(200), 156, 1, target)
    end

    test "finishes even if SP fell below the starting requirement", %{target: target} do
      assert {:casting, casting, _info} =
               Interpreter.begin_cast(linked_priest(15), 156, 1, target)

      drained = put_in(casting.stats.current_state.sp, 14)

      assert {:ok, %{stats: %{current_state: %{sp: 0}}}} =
               Interpreter.complete_cast(drained, 156, 1, target)
    end

    test "equipment procs pay the same charge without a minimum SP check", %{target: target} do
      for {held, left} <- [{200, 125}, {40, 0}, {14, 0}] do
        assert {:ok, %{stats: %{current_state: %{sp: ^left}}}} =
                 Interpreter.proc_cast(linked_priest(held), 156, 1, target)
      end
    end

    test "multiplies after status and equipment SP modifiers have rounded", %{target: target} do
      priest = linked_priest(200)
      :ok = StatusStorage.apply_status(:player, priest.character_id, :sc_spcost_rate, val1: 10)

      priest =
        put_in(priest.stats.modifiers.equipment, %{
          {:skill_use_sp, 156} => 2,
          {:skill_use_sp_rate, 156} => 20
        })

      assert {:ok, %{stats: %{current_state: %{sp: 160}}}} =
               Interpreter.cast(priest, 156, 1, target)
    end
  end

  defp linked_priest(sp) do
    priest =
      build(:player_state,
        stats: %{
          combat_stats: %CombatStats{},
          current_state: %{sp: sp},
          progression: %{job_id: 8, learned_skills: %{156 => 1}}
        }
      )

    :ok = UnitRegistry.register_unit(:player, priest.character_id, PlayerState, priest, self())
    :ok = StatusStorage.apply_status(:player, priest.character_id, :sc_spirit, val1: 1, val2: 454)
    priest
  end

  describe "cast/4" do
    test "issues a single holy magic hit at 125% MATK" do
      caster = caster()

      stub(UnitRegistry, :unit_exists?, fn
        :mob, @target_id -> false
        :player, @target_id -> true
      end)

      expect(Combat, :execute_magic_attack, fn ^caster, @target_id, opts ->
        assert opts[:skill_id] == 156
        assert opts[:skill_level] == 1
        assert opts[:skill_ratio] == 125
        assert opts[:element] == :holy
        {:ok, {:player, @target_id}}
      end)

      assert {:ok, ^caster} = AlHolylight.cast(caster, {:unit, @target_id}, 1, definition())
    end

    test "ends P. Alter on a player target after the holy hit connects" do
      caster = caster()

      stub(UnitRegistry, :unit_exists?, fn
        :mob, @target_id -> false
        :player, @target_id -> true
      end)

      expect(Combat, :execute_magic_attack, fn ^caster, @target_id, _opts ->
        {:ok, {:player, @target_id}}
      end)

      expect(StatusInterpreter, :remove_status, fn :player, @target_id, :sc_p_alter -> :ok end)

      assert {:ok, ^caster} = AlHolylight.cast(caster, {:unit, @target_id}, 1, definition())
    end

    test "propagates an attack error" do
      caster = caster()

      stub(Combat, :execute_magic_attack, fn ^caster, @target_id, _opts ->
        {:error, :target_out_of_range}
      end)

      assert {:error, :target_out_of_range} =
               AlHolylight.cast(caster, {:unit, @target_id}, 1, definition())
    end
  end
end
