defmodule Aesir.ZoneServer.Mmo.Skill.ElementRefusalTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Map.LineOfSight
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup {Aesir.TestEtsSetup, :setup_ets_tables}
  setup :set_mimic_from_context

  setup do
    stub(LineOfSight, :clear?, fn _, _, _ -> true end)
    stub(Resistance, :roll_rate, fn _ -> true end)
    stub(Broadcast, :to_in_range, fn _, _, _, _, packet -> send(self(), packet) end)
    :ok
  end

  test "Stone Curse pays SP but keeps the gemstone when Earth 2 blocks it" do
    target = monster(2)
    gem = %InventoryItem{id: 1, nameid: 716, amount: 2, identify: 1}

    caster =
      build(:player_state,
        character_id: 1001,
        map_name: target.map_name,
        x: 100,
        y: 100,
        inventory: %{1 => gem},
        stats: %{
          combat_stats: %CombatStats{},
          current_state: %{hp: 500, sp: 100},
          derived_stats: %{max_hp: 500, max_sp: 100},
          progression: %{job_id: 2, base_level: 50, job_level: 30, learned_skills: %{16 => 1}}
        }
      )

    :ok = UnitRegistry.register_player(caster, self())
    SpatialIndex.add_player(caster.character_id, 100, 100, caster.map_name)
    result = Interpreter.complete_cast(caster, 16, 1, {:unit, target.instance_id})

    case GameMode.mode() do
      :renewal ->
        assert {:skipped, spent, :element_blocked} = result
        assert spent.stats.current_state.sp == 75
        assert spent.inventory == caster.inventory
        refute_received %SkillEffect{skill_id: 16}
        refute StatusStorage.has_status?(:mob, target.instance_id, :sc_stonewait)

      :pre_renewal ->
        assert {:ok, spent} = result
        assert spent.stats.current_state.sp == 75
        assert spent.inventory[1].amount == 1
        assert_received %SkillEffect{skill_id: 16}
    end
  end

  test "a monster's Elemental Change cannot override Earth 4 with Earth" do
    player =
      build(:player_state,
        character_id: 1002,
        x: 101,
        y: 100,
        stats: %{combat_stats: %CombatStats{}}
      )

    target = put_in(player.stats.modifiers.status_effects, %{element_override: {:earth, 4}})
    :ok = UnitRegistry.register_player(target, self())
    SpatialIndex.add_player(target.character_id, 101, 100, target.map_name)

    caster =
      build(:mob_state,
        instance_id: 3001,
        x: 100,
        y: 100,
        target_ref: {:player, target.character_id}
      )

    :ok = UnitRegistry.register_unit(:mob, 3001, MobState, caster, self())
    SpatialIndex.add_unit(:mob, 3001, 100, 100, caster.map_name)

    row =
      build(:mob_skill_row, skill_id: 1017, skill: "SA_ELEMENTGROUND", level: 1, target: :target)

    assert {:ran, {:error, :element_blocked}} = Executor.run_cast(caster, row, :cast_begin)
    refute_received %SkillEffect{skill_id: 1017}
    refute StatusStorage.has_status?(:player, target.character_id, :sc_elementalchange)
  end

  defp monster(level) do
    mob = build(:mob_state, instance_id: 3002, x: 101, y: 100)
    mob = %{mob | calculated: %{mob.calculated | def_ele: :earth, ele_lv: level}}
    :ok = UnitRegistry.register_unit(:mob, 3002, MobState, mob, self())
    SpatialIndex.add_unit(:mob, 3002, 101, 100, mob.map_name)
    mob
  end
end
