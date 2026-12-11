defmodule Aesir.ZoneServer.Mmo.MobSkill.ExecutorSkillUnitTest do
  @moduledoc """
  A monster's skill cast at the skill-unit cell it holds as its target: the
  damage it shows, the cell's HP and statuses, which it never changes, and the
  cast-end refusals a cell brings.
  """

  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.DelayedHitTestHelper
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.Net.SkillDamage
  alias Aesir.TestMob
  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.MobSkill.Selector
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapState
  alias Aesir.ZoneServer.Mmo.Skills.Assassin.AsSplasher
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.Handlers.CastingHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @map_name "prontera"
  @ice_wall_attrs %{hp: 400, max_hp: 400, flags: [:targetable, :blocks_movement, :icewall]}
  @attacker_stats %{str: 20, agi: 1, vit: 1, int: 1, dex: 1, luk: 1}

  setup :set_mimic_from_context
  setup :setup_ets_tables
  setup :disable_delay

  setup do
    test_pid = self()

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(test_pid, {:packet, packet})
    end)

    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)
    :ok
  end

  test "a monster holding an Ice Wall casts a target row at it: damage shown, HP unchanged" do
    cell = place(87, :wz_icewall, {151, 150}, @ice_wall_attrs)
    mob = monster(cell)
    row = build(:mob_skill_row, skill: "NPC_WATERATTACK", skill_id: 184, level: 1)

    assert {:ok, {:unit, :skill_unit, cell_id} = target} = Executor.cast_target(mob, row)
    assert cell_id == cell.cell_id

    casting = %{mob | casting: %{row: row, unit_target: target}}
    assert {:ran, :ok} = Executor.run_cast(casting, row, :cast_end)
    assert_received {:packet, %SkillDamage{damage: damage}}
    assert damage == pinned_damage()
    assert %{hp: 400} = Storage.get_cell(cell.cell_id)
  end

  test "a status-rider skill at an Ice Wall shows damage and lands no status" do
    cell = place(87, :wz_icewall, {151, 150}, @ice_wall_attrs)
    row = build(:mob_skill_row, skill: "NPC_SLEEPATTACK", skill_id: 182, level: 5)

    assert {:ran, :ok} = Executor.run_cast(monster(cell), row, :cast_begin)
    assert_received {:packet, %SkillDamage{damage: damage}}
    assert damage == pinned_damage()
    refute_received {:skill, {:deferred, _module, _payload}}
  end

  test "an afterskill row fires after Venom Splasher at an Ice Wall, without arming it" do
    cell = place(87, :wz_icewall, {151, 150}, @ice_wall_attrs)
    row = build(:mob_skill_row, skill: "AS_SPLASHER", skill_id: 141, cast_time: 0)

    follow_up =
      build(:mob_skill_row,
        skill: "AL_HEAL",
        skill_id: 28,
        state: :any,
        target: :self,
        condition: %{type: :afterskill, value: 141}
      )

    assert {:ok, casted} = CastingHandler.begin_cast(monster(cell), row, 0)
    assert casted.last_skill_id == 141

    assert Selector.select(casted, [follow_up], now: 1_000, rng: fn _ -> 0 end) ==
             {:cast, follow_up}

    refute StatusStorage.has_status?(:skill_unit, cell.cell_id, :sc_splasher)
  end

  test "a player's Venom Splasher reaches its effect at a wall regardless of its durability" do
    cell = place(87, :wz_icewall, {151, 150}, %{@ice_wall_attrs | hp: 1})
    caster = build(:player_state)
    target = {:unit, cell.cell_id}
    definition = AsSplasher.definition()

    assert :ok = AsSplasher.validate(caster, target, 1, definition)
    result = AsSplasher.cast(caster, target, 1, definition)

    assert result ==
             if(GameMode.mode() == :renewal,
               do: {:ok, caster},
               else: {:failed, caster, :invalid_target}
             )

    refute StatusStorage.has_status?(:skill_unit, cell.cell_id, :sc_splasher)
  end

  test "an attack skill that may not hit traps is refused at a live trap at cast end" do
    cell =
      place(116, :ht_landmine, {151, 150}, %{
        hp: 3_500,
        max_hp: 3_500,
        flags: [:targetable],
        state: %{trap_target: true}
      })

    mob = monster(cell)
    row = build(:mob_skill_row, skill: "NPC_WATERATTACK", skill_id: 184, level: 1)
    casting = %{mob | casting: %{row: row, unit_target: {:unit, :skill_unit, cell.cell_id}}}

    assert {:refused, :invalid_target} = Executor.run_cast(casting, row, :cast_end)
    refute_received {:packet, %SkillDamage{}}
  end

  test "a live trap's target refusal takes precedence over a blocked projectile line" do
    cell =
      place(116, :ht_landmine, {152, 150}, %{
        hp: 3_500,
        max_hp: 3_500,
        flags: [:targetable],
        state: %{trap_target: true}
      })

    mob = monster(cell)
    row = build(:mob_skill_row, skill: "NPC_WATERATTACK", skill_id: 184, level: 1)
    casting = %{mob | casting: %{row: row, unit_target: {:unit, :skill_unit, cell.cell_id}}}
    stub(Cell, :blocks_projectiles?, fn @map_name, x, y -> {x, y} == {151, 150} end)

    assert {:refused, :invalid_target} = Executor.run_cast(casting, row, :cast_end)
  end

  test "a target-anchored around row centers on the held cell" do
    cell = place(87, :wz_icewall, {155, 150}, @ice_wall_attrs)
    row = build(:mob_skill_row, skill: "WZ_HEAVENDRIVE", skill_id: 91, target: :around5)

    assert {:ok, {:ground, x, y, :around5}} = Executor.resolve_target(monster(cell), row)
    assert Geometry.chebyshev_distance(x, y, 155, 150) <= 1
  end

  test "a support skill at an Ice Wall settles without acting on it" do
    cell = place(87, :wz_icewall, {151, 150}, @ice_wall_attrs)
    row = build(:mob_skill_row, skill: "AL_HEAL", skill_id: 28, level: 1)

    assert {:ran, :ok} = Executor.run_cast(monster(cell), row, :cast_begin)
    assert %{hp: 400} = Storage.get_cell(cell.cell_id)
  end

  test "a summon's Potion Pitcher reaches its owner's party member's wall but not a stranger's" do
    owner = build(:player_state, map_name: @map_name, party_id: 17)
    :ok = UnitRegistry.register_player(owner, self())
    member = build(:player_state, map_name: @map_name, party_id: 17)
    wall = place(87, :wz_icewall, {151, 150}, @ice_wall_attrs, member)
    other = place(87, :wz_icewall, {150, 151}, @ice_wall_attrs)
    summon = %{monster(wall) | owner_player_id: owner.character_id}
    row = build(:mob_skill_row, skill: "AM_POTIONPITCHER", skill_id: 231)

    assert {:refused, :invalid_target} =
             Executor.run_cast(
               %{summon | target_ref: {:skill_unit, other.cell_id}},
               row,
               :cast_begin
             )

    assert {:ran, :ok} = Executor.run_cast(summon, row, :cast_begin)
  end

  test "a cast at a cell no longer present is refused" do
    cell = place(87, :wz_icewall, {151, 150}, @ice_wall_attrs)
    mob = monster(cell)
    row = build(:mob_skill_row, skill: "NPC_WATERATTACK", skill_id: 184, level: 1)
    casting = %{mob | casting: %{row: row, unit_target: {:unit, :skill_unit, cell.cell_id}}}
    :ok = Storage.delete_cell(cell.cell_id)

    assert {:refused, :no_target} = Executor.run_cast(casting, row, :cast_end)
  end

  test "the concealment check passes for a cell target" do
    cell = place(87, :wz_icewall, {151, 150}, @ice_wall_attrs)
    row = build(:mob_skill_row, skill: "NPC_WATERATTACK", skill_id: 184, level: 1)

    mob = monster(cell)
    cell_id = cell.cell_id
    assert {:ok, {:unit, :skill_unit, ^cell_id}} = Executor.resolve_target(mob, row)
    assert :ok = Executor.check_target(mob, row, :cast_begin)
  end

  # Renewal: status ATK (STR 20 + level 30) and no weapon ATK. Pre-renewal:
  # no status ATK and a fixed 80 weapon ATK. No DEF on the default cell.
  defp pinned_damage, do: if(GameMode.mode() == :renewal, do: 50, else: 80)

  defp monster(cell) do
    atk = if GameMode.mode() == :renewal, do: 0, else: 80

    mob =
      build(:mob_state,
        instance_id: System.unique_integer([:positive]),
        mob_data:
          TestMob.definition(
            atk: atk,
            atk2: atk,
            level: 30,
            stats: @attacker_stats,
            skill_range: 9
          ),
        map_name: @map_name,
        x: 150,
        y: 150,
        target_ref: {:skill_unit, cell.cell_id}
      )
      |> TestMob.publish()

    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, mob.instance_id, 150, 150, @map_name)
    mob
  end

  defp place(
         skill_id,
         skill_name,
         position,
         cell_attrs,
         placer \\ build(:player_state, map_name: @map_name)
       ) do
    :ok = UnitRegistry.register_player(placer, self())

    manager =
      start_supervised!(
        {Manager,
         name: nil,
         schedule_tick: fn _pid, _interval -> :ok end,
         unit_available?: fn _unit_type, _unit_id, _map_name -> true end},
        id: make_ref()
      )

    group_id = System.unique_integer([:positive])
    trap_state = if skill_name == :ht_landmine, do: %{trap: %TrapState{phase: :armed}}, else: %{}

    :ok =
      Manager.register(manager, %Group{
        group_id: group_id,
        skill_id: skill_id,
        skill_name: skill_name,
        level: 1,
        caster_id: placer.character_id,
        caster_type: :player,
        map_name: @map_name,
        center: position,
        cells: [position],
        next_tick_at: 0,
        expires_at: 1_000_000,
        interval: 1_000,
        visibility: :public,
        state: Map.put(trap_state, :cell_attrs, %{position => cell_attrs})
      })

    [cell] = Storage.get_cells_by_group(group_id)
    cell
  end
end
