defmodule Aesir.ZoneServer.Mmo.Skills.NonPlayerSupportTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.MobSkill.Selector
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats.Equipment
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @coatings [{234, :sc_cp_weapon}, {235, :sc_cp_shield}, {236, :sc_cp_armor}, {237, :sc_cp_helm}]

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  setup do
    stub(Resistance, :roll_success, fn _rate -> true end)
    stub(Resistance, :roll_rate, fn _rate -> true end)

    test_pid = self()

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(test_pid, {:broadcast, packet})
      :ok
    end)

    mob = build(:mob_state, instance_id: 1_000_001, skill_state: :berserk)
    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, mob.instance_id, mob.x, mob.y, mob.map_name)
    %{mob: mob}
  end

  test "individual coatings work even when the recipient is a monster without equipment", %{
    mob: mob
  } do
    id = mob.instance_id

    for {skill, status} <- @coatings do
      cast(mob, skill, :self, 2)

      assert %{val1: 2, source_type: :mob, source_id: ^id, expires_at: expiry, started_at: start} =
               StatusStorage.get_status(:mob, id, status)

      assert expiry - start == 240_000
      assert_received {:broadcast, %SkillEffect{skill_id: ^skill, src_id: ^id, result: 1}}
    end
  end

  test "Full Protection shows success on a monster but does not coat it", %{mob: mob} do
    id = mob.instance_id
    cast(mob, 479, :self, 2)

    assert_received {:broadcast, %SkillEffect{skill_id: 479, target_id: ^id, result: 1}}

    for {_skill, status} <- @coatings do
      refute StatusStorage.has_status?(:mob, id, status)
    end
  end

  test "a monster shows the coating and endow outcomes on a skill unit", %{mob: mob} do
    manager =
      start_supervised!(
        {Manager,
         name: nil,
         clock: fn -> 0 end,
         schedule_tick: fn _, _ -> :ok end,
         unit_available?: fn _, _, _ -> true end}
      )

    point = {mob.x + 1, mob.y}

    wall = %Group{
      group_id: 1,
      caster_type: :mob,
      caster_id: mob.instance_id,
      skill_name: :wz_icewall,
      skill_id: 87,
      level: 1,
      map_name: mob.map_name,
      center: point,
      cells: [point],
      next_tick_at: 1_000,
      expires_at: 10_000,
      interval: 1_000,
      visibility: :public,
      state: %{
        cell_attrs: %{
          point => %{hp: 200, max_hp: 200, flags: [:targetable, :blocks_movement, :icewall]}
        }
      }
    }

    :ok = Manager.register(manager, wall)
    [%{cell_id: id}] = Storage.get_cells_by_group(wall.group_id)

    for {skill, result} <- [{234, 0}, {479, 1}, {280, 0}] do
      cast(%{mob | target_ref: {:skill_unit, id}}, skill, :target, 1)

      assert_received {:broadcast,
                       %SkillEffect{skill_id: ^skill, target_id: ^id, result: ^result}}
    end
  end

  test "a monster's Full Protection coats only the player recipient's worn pieces", %{mob: mob} do
    mob_id = mob.instance_id

    player =
      build(:player_state,
        map_name: mob.map_name,
        x: mob.x + 1,
        y: mob.y,
        stats: %{combat_stats: %CombatStats{}, equipment: %Equipment{armor: 2301}}
      )

    id = player.character_id
    :ok = UnitRegistry.register_unit(:player, id, PlayerState, player, self())
    :ok = SpatialIndex.add_player(id, player.x, player.y, player.map_name)

    cast(%{mob | target_ref: {:player, id}}, 479, :target, 2)

    assert %{val1: 2, source_type: :mob, source_id: ^mob_id} =
             StatusStorage.get_status(:player, id, :sc_cp_armor)

    refute StatusStorage.has_status?(:player, id, :sc_cp_weapon)

    assert_received {:broadcast,
                     %SkillEffect{skill_id: 479, src_id: ^mob_id, target_id: ^id, result: 1}}
  end

  test "Gunslinger buffs start on the self-casting monster, and Madness Canceller can end", %{
    mob: mob
  } do
    id = mob.instance_id

    for {skill, status, duration} <- [
          {505, :sc_adjustment, 30_000},
          {506, :sc_increasing, 60_000},
          {504, :sc_madnesscancel, 15_000}
        ] do
      cast(mob, skill, :self, 1)

      assert %{val1: 1, source_type: :mob, source_id: ^id, expires_at: expiry, started_at: start} =
               StatusStorage.get_status(:mob, id, status)

      assert expiry - start == duration
      assert_received {:broadcast, %SkillEffect{skill_id: ^skill, target_id: ^id, result: 1}}
    end

    refute StatusStorage.has_status?(:mob, id, :sc_adjustment)

    cast(mob, 504, :self, 1)
    refute StatusStorage.has_status?(:mob, id, :sc_madnesscancel)
    assert_received {:broadcast, %SkillEffect{skill_id: 504, target_id: ^id, result: 0}}
  end

  defp cast(mob, skill_id, target, level) do
    row = build(:mob_skill_row, skill_id: skill_id, target: target, level: level)
    assert {:cast, ^row} = Selector.select(mob, [row], rng: fn _bound -> 0 end)
    assert {:ran, :ok} = Executor.run_cast(mob, row, :cast_begin)
  end
end
