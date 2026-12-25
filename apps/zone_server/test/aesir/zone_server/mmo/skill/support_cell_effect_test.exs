defmodule Aesir.ZoneServer.Mmo.Skill.SupportCellEffectTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  import Mimic

  alias Aesir.Commons.Models.Character
  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Mmo.Skill.CastExecution
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    manager =
      start_supervised!(
        {Manager,
         name: nil,
         clock: fn -> 0 end,
         schedule_tick: fn _, _ -> :ok end,
         unit_available?: fn _, _, _ -> true end}
      )

    point = {51, 50}

    group = %Group{
      group_id: 1,
      caster_type: :player,
      caster_id: 1000,
      skill_name: :wz_icewall,
      skill_id: 87,
      level: 1,
      map_name: "prontera",
      center: point,
      cells: [point],
      next_tick_at: 1000,
      expires_at: 10000,
      interval: 1000,
      visibility: :public,
      state: %{
        cell_attrs: %{
          point => %{hp: 200, max_hp: 200, flags: [:targetable, :blocks_movement, :icewall]}
        }
      }
    }

    :ok = Manager.register(manager, group)
    [%{cell_id: id}] = Storage.get_cells_by_group(group.group_id)
    stub(Broadcast, :to_in_range, fn "prontera", 51, 50, _, packet -> send(self(), packet) end)

    caster =
      PlayerState.new(%Character{
        id: 1000,
        account_id: 1000,
        name: "Caster",
        class: 4,
        sex: "M",
        last_map: "prontera",
        last_x: 50,
        last_y: 50,
        base_level: 50,
        hp: 100,
        sp: 100
      })

    %{caster: caster, id: id}
  end

  test "unconditional effects succeed but a status cannot start on a cell", %{
    caster: caster,
    id: id
  } do
    for {skill, result} <- [
          {34, 1},
          {29, 1},
          {35, 1},
          {53, 1},
          {72, 1},
          {68, 0},
          {71, 0},
          {73, 0},
          {256, 0},
          {361, 0}
        ] do
      source = if skill == 73, do: id, else: 1000
      assert {:ok, ^caster} = cast(caster, skill, id)

      assert_received %SkillEffect{
        skill_id: ^skill,
        src_id: ^source,
        target_id: ^id,
        result: ^result,
        level: 1
      }
    end

    assert {:failed, ^caster, :skill_failed} = cast(caster, 138, id)
    assert_received %SkillEffect{skill_id: 138, target_id: ^id, result: 0}
    refute_received %SkillEffect{}
  end

  test "Heal displays the caster's heal amount without healing the wall", %{
    caster: caster,
    id: id
  } do
    caster = put_in(caster.stats.base_stats.int, 30)
    caster = put_in(caster.stats.combat_stats.heal_matk_min, 10)
    caster = put_in(caster.stats.combat_stats.heal_matk_max, 10)
    amount = if Aesir.Commons.GameMode.mode() == :renewal, do: 58, else: 120
    assert {:ok, ^caster} = cast(caster, 28, id)
    assert_received %SkillEffect{skill_id: 28, target_id: ^id, level: ^amount, result: 1}
  end

  test "a monster's Potion Pitcher shows the throw and source-less HP on the wall", %{id: id} do
    mob = build(:mob_state, instance_id: 3001)
    assert {:ok, ^mob} = cast(mob, 231, id)
    assert_received %SkillEffect{skill_id: 231, src_id: 3001, target_id: ^id, result: 1}
    assert_received %SkillEffect{skill_id: 28, src_id: 0, target_id: ^id, level: hp}
    assert hp in 73..106
  end

  defp cast(caster, skill, id) do
    {:ok, definition} = Catalog.by_id(skill)
    {:ok, module} = Catalog.module_for(definition.name)
    CastExecution.cast_at_skill_unit(module, caster, {:unit, id}, 1, definition)
  end
end
