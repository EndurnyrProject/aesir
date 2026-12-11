defmodule Aesir.ZoneServer.Unit.Mob.AISkillUnitTargetTest do
  @moduledoc """
  Verifies how the hard AI think holds a skill-unit cell as its target: the
  cell is kept while it stands on the monster's map, the attack order swings
  at it only while it is the monster's enemy and unlocks it otherwise, a
  strictly closer enemy from the search replaces it, and the chase or the
  immobile fallback applies to it as to any target.
  """

  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Cell
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Cells
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapCombat
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapState
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapTransition
  alias Aesir.ZoneServer.Unit.Mob.AIStateMachine
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  @bash 5

  setup do
    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", MapData.new("prontera", 200, 200)})
    test_pid = self()

    stub(Combat, :execute_mob_attack, fn _state, target ->
      send(test_pid, {:swing, target})
      :ok
    end)

    %{owner: player(150, 150)}
  end

  test "a monster keeps a present Ice Wall target across a think", %{owner: owner} do
    wall = ice_wall(owner, 106, 100)

    kept = think(%{plant(owner) | target_ref: wall})

    assert kept.target_ref == wall
  end

  test "a cell no longer stored, or on another map, is dropped at the next think", %{
    owner: owner
  } do
    {:skill_unit, removed_id} = removed = ice_wall(owner, 106, 100)
    :ok = Storage.delete_cell(removed_id)
    elsewhere = ice_wall(owner, 106, 100, "geffen")

    for wall <- [removed, elsewhere] do
      assert think(%{plant(owner) | target_ref: wall}).target_ref == nil
    end
  end

  test "an attack order on an Ice Wall in range swings at it", %{owner: owner} do
    wall = ice_wall(owner, 103, 100)

    attacking = think(%{plant(owner) | target_ref: wall})

    assert_received {:swing, ^wall}
    assert {attacking.target_ref, attacking.attack_target} == {wall, wall}
  end

  test "an attack order on a trap after a skill that may not hit traps unlocks the target", %{
    owner: owner
  } do
    trap = trap(owner, 103, 100)

    unlocked = think(%{plant(owner) | target_ref: trap, last_skill_id: @bash})

    assert unlocked.target_ref == nil
    refute_received {:swing, _target}
  end

  test "a used trap stays held out of range but is refused by the attack order", %{owner: owner} do
    now = System.system_time(:millisecond)
    {:skill_unit, id} = trap = trap(owner, 106, 100)
    cell = Storage.get_cell(id)
    group = Storage.get(cell.group_id)
    holding = think(%{plant(owner) | target_ref: trap, last_canmove: now}, now)
    monster(100, 106)

    used = TrapTransition.transition(group, :used, now + TrapTransition.sprung_lifetime())
    :ok = Storage.update(used)
    :ok = Cells.remove_indexes(cell)

    kept = think(holding, now + 100)
    assert kept.target_ref == trap

    assert think(%{kept | x: 103}, now + 200).target_ref == nil
    refute_received {:swing, _target}
  end

  test "a strictly closer enemy found by search replaces a held cell", %{owner: owner} do
    wall = ice_wall(owner, 106, 100)
    holding = %{plant(owner) | target_ref: wall}
    monster(100, 106)

    assert think(holding).target_ref == wall

    closer = monster(100, 105)

    assert think(holding).target_ref == {:mob, closer.instance_id}
  end

  test "an immobile monster drops an out-of-range cell after the unlock time", %{owner: owner} do
    now = System.system_time(:millisecond)
    wall = ice_wall(owner, 106, 100)
    holding = %{plant(owner) | target_ref: wall}

    assert think(%{holding | last_canmove: now - 2000}, now).target_ref == wall
    assert think(%{holding | last_canmove: now - 2001}, now).target_ref == nil
  end

  test "a movable monster walks toward an out-of-range cell", %{owner: owner} do
    wall = ice_wall(owner, 105, 100)

    chasing =
      think(%{
        build(:mob_state,
          instance_id: System.unique_integer([:positive]),
          x: 100,
          y: 100,
          mob_data:
            build(:mob_definition,
              modes: [:can_move, :can_attack],
              attack_range: 1,
              chase_range: 12
            ),
          process_pid: self()
        )
        | target_ref: wall
      })

    assert {chasing.target_ref, chasing.chase_target, chasing.movement_state} ==
             {wall, wall, :moving}
  end

  defp think(state, now \\ System.system_time(:millisecond)),
    do: AIStateMachine.process_ai(state, now)

  defp player(x, y) do
    player = build(:player_state, x: x, y: y, map_name: "prontera")
    :ok = UnitRegistry.register_player(player, self())
    SpatialIndex.add_unit(:player, player.character_id, x, y, "prontera")
    player
  end

  defp monster(x, y) do
    monster =
      build(:mob_state,
        instance_id: System.unique_integer([:positive]),
        x: x,
        y: y,
        mob_data: build(:mob_definition, modes: [:aggressive, :can_attack])
      )

    :ok = UnitRegistry.register_unit(:mob, monster.instance_id, MobState, monster, self())
    SpatialIndex.add_unit(:mob, monster.instance_id, x, y, "prontera")
    monster
  end

  defp plant(owner) do
    build(:mob_state,
      instance_id: System.unique_integer([:positive]),
      x: 100,
      y: 100,
      mob_data:
        build(:mob_definition,
          modes: [:aggressive, :can_attack],
          attack_range: 4,
          skill_range: 10,
          chase_range: 12
        ),
      owner_player_id: owner.character_id,
      summon_kind: :flora,
      process_pid: self()
    )
  end

  defp ice_wall(placer, x, y, map_name \\ "prontera") do
    group = store_group(placer, 87, :wz_icewall, map_name, %{})
    attrs = %{hp: 400, max_hp: 400, flags: [:targetable, :blocks_movement, :icewall]}
    place(group, attrs, x, y)
  end

  defp trap(placer, x, y) do
    group = store_group(placer, 116, :ht_landmine, "prontera", %{trap: %TrapState{phase: :armed}})
    place(group, TrapCombat.cell_attrs(group), x, y)
  end

  defp store_group(placer, skill_id, skill_name, map_name, state) do
    group =
      build(:skill_unit_group,
        caster_type: :player,
        caster_id: placer.character_id,
        skill_id: skill_id,
        skill_name: skill_name,
        map_name: map_name,
        state: state
      )

    :ok = Storage.insert(group)
    group
  end

  defp place(group, attrs, x, y) do
    {:ok, cell} =
      build(:skill_unit_cell, group_id: group.group_id, map_name: group.map_name, x: x, y: y)
      |> Map.from_struct()
      |> Map.merge(attrs)
      |> Cell.new()

    :ok = Storage.insert_cell(cell)
    :ok = Cells.register_target(cell)
    {:skill_unit, cell.cell_id}
  end
end
