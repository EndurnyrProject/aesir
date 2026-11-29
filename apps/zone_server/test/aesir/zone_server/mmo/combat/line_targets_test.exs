defmodule Aesir.ZoneServer.Mmo.Combat.LineTargetsTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.GatType
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Combat.LineTargets
  alias Aesir.ZoneServer.Mmo.MobManagement.Mobs
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  test "a lane starts at its offset and skips a unit behind a wall" do
    map = MapData.new("lane_map", 200, 200) |> MapData.set_cell(102, 101, GatType.wall())
    true = :ets.insert(EtsTable.table_for(:map_cache), {"lane_map", map})
    caster = lane_caster("lane_map")

    for {id, x, y} <- [{2101, 101, 100}, {2102, 102, 100}, {2103, 103, 102}] do
      register_mob(id, "lane_map", x, y)
    end

    lane = &LineTargets.select("lane_map", {100, 100}, {109, 100}, caster, &1)

    assert lane.(length: 1, width: 2, offset: 2) == [{:mob, 2102}]
    assert Enum.sort(lane.(length: 5, width: 2)) == [{:mob, 2101}, {:mob, 2102}]
  end

  defp lane_caster(map_name) do
    :character
    |> Aesir.Factory.build(
      id: 1000,
      account_id: 1000,
      name: "Lane caster",
      last_map: map_name,
      last_x: 100,
      last_y: 100,
      hp: 100,
      sp: 100,
      class: 0,
      sex: "M"
    )
    |> PlayerState.new()
    |> PlayerState.to_combatant()
  end

  defp register_mob(id, map_name, x, y) do
    {:ok, definition} = Mobs.by_id(1002)
    mob = build(:mob_state, instance_id: id, mob_data: definition, map_name: map_name, x: x, y: y)
    :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, id, x, y, map_name)
  end

  test "a monster's lane admits enemy traps only for trap-targeting skills and Ice Wall on request; a player's admits neither" do
    true =
      :ets.insert(
        EtsTable.table_for(:map_cache),
        {"lane_units", MapData.new("lane_units", 40, 40)}
      )

    now = System.monotonic_time(:millisecond)

    manager =
      start_supervised!(
        {Manager,
         name: nil,
         clock: fn -> now end,
         schedule_tick: fn _, _ -> :ok end,
         unit_available?: fn _, _, _ -> true end}
      )

    Process.put({Manager, :server}, manager)

    owner =
      PlayerState.new(%Character{
        id: 2201,
        account_id: 2201,
        name: "Trapper",
        last_map: "lane_units",
        last_x: 30,
        last_y: 30,
        class: 11,
        sex: "F",
        base_level: 20,
        job_level: 20,
        hp: 100,
        sp: 100
      })

    :ok = UnitRegistry.register_unit(:player, 2201, PlayerState, owner, self())
    {:ok, trap} = Unit.place(owner, :ht_landmine, 1, {12, 10})
    {:ok, wall} = Unit.place(owner, :wz_icewall, 1, {14, 10})
    [trap_cell] = Storage.get_cells_by_group(trap.group_id)

    lane_walls =
      for cell <- Storage.get_cells_by_group(wall.group_id),
          cell.x in 10..14,
          cell.y in 9..11,
          do: {:skill_unit, cell.cell_id}

    assert {:skill_unit,
            Enum.find(Storage.get_cells_by_group(wall.group_id), &({&1.x, &1.y} == {14, 10})).cell_id} in lane_walls

    skill_units = [{:skill_unit, trap_cell.cell_id} | lane_walls]

    register_mob(2202, "lane_units", 10, 10)
    {:ok, {_module, mob, _pid}} = UnitRegistry.get_unit(:mob, 2202)
    monster = MobState.to_combatant(mob)

    lane = fn caster, opts ->
      "lane_units"
      |> LineTargets.select({10, 10}, {19, 10}, caster, [length: 5, width: 1] ++ opts)
      |> Enum.sort()
    end

    assert lane.(monster, target_skill_units: true) == [{:skill_unit, trap_cell.cell_id}]
    assert lane.(monster, hits_ice_wall: true) == Enum.sort(lane_walls)

    assert lane.(monster, target_skill_units: true, hits_ice_wall: true) ==
             Enum.sort(skill_units)

    assert lane.(lane_caster("lane_units"), target_skill_units: true, hits_ice_wall: true) ==
             [{:mob, 2202}]
  end

  test "default line excludes a neighbour that the lane includes" do
    caster = lane_caster("prontera")

    for {id, x, y} <- [{2001, 105, 100}, {2002, 105, 101}] do
      register_mob(id, "prontera", x, y)
    end

    assert LineTargets.select("prontera", {100, 100}, {109, 100}, caster) == [{:mob, 2001}]

    assert Enum.sort(
             LineTargets.select("prontera", {100, 100}, {109, 100}, caster, length: 14, width: 1)
           ) == [{:mob, 2001}, {:mob, 2002}]
  end
end
