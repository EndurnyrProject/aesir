defmodule Aesir.ZoneServer.Mmo.Skill.EffectTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Id, as: SkillUnitId
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Npc.SkillCaster
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @target_id 2_000

  setup :set_mimic_from_context

  setup do
    test_pid = self()

    stub(Broadcast, :to_in_range, fn map, x, y, _range, packet ->
      send(test_pid, {:broadcast, {map, x, y}, packet})
      :ok
    end)

    stub(TargetResolver, :resolve_target_position, fn
      @target_id -> {:ok, :player, {160, 155, "prontera"}}
      {:player, @target_id} -> {:ok, :player, {160, 155, "prontera"}}
      _other -> {:error, :target_not_found}
    end)

    :ok
  end

  test "shows the caster as source by default and the target when declared" do
    casters = [
      {build(:player_state, character_id: 1_000), 1_000},
      {build(:mob_state, instance_id: 3_000), 3_000},
      {SkillCaster.new(4_000, 99, 60, {150, 150}, "prontera"), 4_000}
    ]

    for {caster, caster_id} <- casters do
      :ok = Effect.show(caster, {:unit, @target_id}, 3, build(:skill_definition, id: 29))

      assert_received {:broadcast, {"prontera", 160, 155},
                       %SkillEffect{
                         skill_id: 29,
                         level: 3,
                         src_id: ^caster_id,
                         target_id: @target_id,
                         result: 1
                       }}

      declared = build(:skill_definition, id: 29, effect_source: :target)
      :ok = Effect.show(caster, {:unit, {:player, @target_id}}, 3, declared)

      assert_received {:broadcast, {"prontera", 160, 155},
                       %SkillEffect{src_id: @target_id, target_id: @target_id}}
    end
  end

  test "reports result 0 for each refusal shape" do
    caster = build(:player_state, character_id: 1_000)
    definition = build(:skill_definition, id: 29)

    for {outcome, result} <- [
          {:ok, 1},
          {{:ok, []}, 1},
          {{:ok, :value, []}, 1},
          {{:error, :refused}, 0},
          {{:error, :refused, []}, 0}
        ] do
      :ok = Effect.show(caster, {:unit, @target_id}, 3, definition, outcome)
      assert_received {:broadcast, _origin, %SkillEffect{result: ^result}}
    end
  end

  test "marks an unleveled skill" do
    caster = build(:player_state, character_id: 1_000)

    :ok = Effect.show(caster, :self, 3, build(:skill_definition, id: 51))

    assert_received {:broadcast, {"prontera", 150, 150},
                     %SkillEffect{level_display: :SKILL_LEVEL_DISPLAY_LEVEL}}

    unleveled = build(:skill_definition, id: 51, effect_level: :unleveled)
    :ok = Effect.show(caster, :self, 3, unleveled)

    assert_received {:broadcast, {"prontera", 150, 150},
                     %SkillEffect{
                       level: 3,
                       level_display: :SKILL_LEVEL_DISPLAY_UNLEVELED,
                       src_id: 1_000,
                       target_id: 1_000
                     }}
  end

  test "accepts the monster executor's raw unit target" do
    caster = build(:mob_state, instance_id: 3_000)

    :ok = Effect.show(caster, {:unit, :player, @target_id}, 1, build(:skill_definition, id: 29))

    assert_received {:broadcast, {"prontera", 160, 155},
                     %SkillEffect{src_id: 3_000, target_id: @target_id}}
  end

  test "falls back to the caster's cell when the target has no position" do
    caster = build(:player_state, character_id: 1_000)

    :ok = Effect.show(caster, {:unit, {:player, 2_001}}, 1, build(:skill_definition, id: 29))

    assert_received {:broadcast, {"prontera", 150, 150}, %SkillEffect{target_id: 2_001}}
  end

  test "show_as sends another skill's id with no source" do
    :ok = Effect.show_as(0, {:player, @target_id}, 28, 1_145)

    assert_received {:broadcast, {"prontera", 160, 155},
                     %SkillEffect{
                       skill_id: 28,
                       level: 1_145,
                       level_display: :SKILL_LEVEL_DISPLAY_LEVEL,
                       src_id: 0,
                       target_id: @target_id,
                       result: 1
                     }}
  end

  test "show_as sends nothing for a target with no position" do
    :ok = Effect.show_as(0, {:player, 2_001}, 28, 1_145)

    refute_received {:broadcast, _origin, _packet}
  end

  describe "a skill-unit target" do
    setup :setup_ets_tables

    test "shows its effect at the stored cell without asking the unit manager" do
      stub(TargetResolver, :resolve_target_position, fn ref ->
        Mimic.call_original(TargetResolver, :resolve_target_position, [ref])
      end)

      cell =
        build(:skill_unit_cell,
          cell_id: SkillUnitId.first() + 7,
          map_name: "prontera",
          x: 153,
          y: 151
        )

      :ok = Storage.insert_cell(cell)
      :ok = UnitRegistry.register_skill_unit(cell, self())
      reject(&Manager.targetable_cell/2)
      caster = build(:player_state, character_id: 1_000)
      definition = build(:skill_definition, id: 122)

      :ok = Effect.show(caster, {:unit, {:skill_unit, cell.cell_id}}, 1, definition)

      assert_received {:broadcast, {"prontera", 153, 151}, %SkillEffect{target_id: target_id}}
      assert target_id == cell.cell_id
    end
  end
end
