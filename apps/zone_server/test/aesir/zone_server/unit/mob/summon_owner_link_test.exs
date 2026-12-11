defmodule Aesir.ZoneServer.Unit.Mob.SummonOwnerLinkTest do
  # The summon's death path broadcasts on the shared PubSub.
  use ExUnit.Case, async: false
  use Mimic

  import Aesir.TestEtsSetup

  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.MobManagement.MobMode
  alias Aesir.ZoneServer.Mmo.MobManagement.Mobs
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn.SpawnArea
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Cell
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Id, as: SkillUnitId
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapCombat
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapState
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.PlayerStateFixture
  alias Aesir.ZoneServer.Unit.Mob.AIStateMachine
  alias Aesir.ZoneServer.Unit.Mob.Handlers.AiHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Mob.Slaves
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @map "summon_link"
  @far_map "summon_link_far"

  setup :setup_ets_tables
  setup :set_mimic_from_context

  setup do
    :ets.insert(EtsTable.table_for(:map_cache), {@map, MapData.new(@map, 50, 50)})
    stub(Coordinator, :mob_died, fn _map, _id, _char_id -> :ok end)
    :ok
  end

  test "the summon dies when its owner is unregistered" do
    register_player(10, 20, 20)
    register_player(11, 23, 20)
    UnitRegistry.unregister_unit(:player, 10)

    {:noreply, ticked} = AiHandler.handle_ai_tick(%{summon(2) | spotted_by: MapSet.new([11])})

    assert ticked.is_dead
    assert ticked.hp == 0
  end

  test "the summon dies with no killer when its owner is dead" do
    expect(Coordinator, :mob_died, fn @map, 2, nil -> :ok end)
    register_player(10, 20, 20, %{action_state: :dead})

    assert {:halt, dead} = Slaves.process(summon(2), 1_000)
    assert dead.is_dead
    assert MobState.typed_damage_log(dead) == []
  end

  test "the summon dies with no killer when its owner's row outlives the owner's session" do
    expect(Coordinator, :mob_died, fn @map, 2, nil -> :ok end)
    {pid, ref} = spawn_monitor(fn -> :ok end)
    assert_receive {:DOWN, ^ref, :process, ^pid, _reason}
    UnitRegistry.register_unit(:player, 10, PlayerState, player(10, 20, 20, %{}), pid)
    SpatialIndex.add_unit(:player, 10, 20, 20, @map)

    assert {:halt, dead} = Slaves.process(summon(2), 1_000)
    assert dead.is_dead
    assert MobState.typed_damage_log(dead) == []
  end

  test "the summon holds while its owner is off the grid" do
    register_mob(3, 25, 20)
    owner = player(10, 20, 20, attacking(3))
    UnitRegistry.register_unit(:player, 10, PlayerState, owner, self())
    summon = summon(2)

    assert {:cont, ^summon} = Slaves.process(summon, 1_000)
  end

  test "on GvG ground the summon dies when its owner is on another map; elsewhere it lives" do
    owner = player(10, 20, 20, %{map_name: @far_map})
    UnitRegistry.register_unit(:player, 10, PlayerState, owner, self())
    SpatialIndex.add_unit(:player, 10, 20, 20, @far_map)

    assert {:cont, alive} = Slaves.process(summon(2), 1_000)
    refute alive.is_dead

    :ok = MapFlags.set_runtime(@map, :gvg_te, true)
    assert {:halt, dead} = Slaves.process(summon(2), 1_000)
    assert dead.is_dead
    :ok = MapFlags.clear_runtime(@map, :gvg_te)
  end

  test "an idle summon locks onto its owner's attack target, else chase target, else an enemy skill target" do
    register_mob(3, 25, 20)
    register_mob(4, 26, 20)
    register_player(11, 23, 20)

    register_player(10, 20, 20, Map.put(attacking(3), :casting, %{target: {:unit, {:mob, 4}}}))
    assert {:halt, %{target_ref: {:mob, 3}}} = Slaves.process(summon(2), 1_000)

    register_player(10, 20, 20, %{
      action_state: :combat_moving,
      combat_target_id: 4,
      combat_action_type: 7
    })

    assert {:halt, %{target_ref: {:mob, 4}}} = Slaves.process(summon(2), 1_000)

    register_player(10, 20, 20, %{casting: %{target: {:unit, {:mob, 3}}}})
    assert {:halt, %{target_ref: {:mob, 3}}} = Slaves.process(summon(2), 1_000)

    # a non-enemy skill target is not taken
    register_player(10, 20, 20, %{casting: %{target: {:unit, {:player, 11}}}})
    assert {:cont, %{target_ref: nil}} = Slaves.process(summon(2), 1_000)
  end

  test "a summon that cannot attack stamps its link time but does not take its owner's target" do
    register_mob(3, 25, 20)
    register_player(10, 20, 20, attacking(3))
    sphere = %{summon(2, 1142) | summon_kind: :sphere}

    assert {:cont, %{target_ref: nil, last_linktime: 1_000}} = Slaves.process(sphere, 1_000)

    :ok = StatusStorage.apply_status(:mob, 2, :sc_stun)
    assert {:cont, %{target_ref: nil, last_linktime: 1_000}} = Slaves.process(summon(2), 1_000)
  end

  test "an owner's attack target that has left links nothing, even while the owner casts at an enemy" do
    register_mob(4, 26, 20)
    register_player(10, 20, 20, Map.put(attacking(3), :casting, %{target: {:unit, 4}}))

    assert {:cont, %{target_ref: nil}} = Slaves.process(summon(2), 1_000)
  end

  test "an owner's cast at an Ice Wall counts as the summon's enemy target" do
    cell_id = SkillUnitId.first()
    place_ice_wall(cell_id, 24, 20)
    register_player(10, 20, 20, %{casting: %{target: {:unit, cell_id}}})

    assert {_step, linked} = Slaves.process(summon(2), 1_000)
    assert linked.last_linktime == 1_000
  end

  test "a summon with a target switches to a strictly closer enemy monster" do
    stub(Combat, :execute_mob_attack, fn _state, _target -> :ok end)
    register_mob(3, 25, 20)
    register_mob(4, 23, 22)
    register_player(10, 20, 20)

    thought = AIStateMachine.process_ai(%{summon(2) | target_ref: {:mob, 3}}, 1_000)

    assert thought.target_ref == {:mob, 4}
  end

  test "an unspotted summon's lazy think does nothing; a spotted one runs the owner step" do
    register_mob(3, 25, 20)
    register_mob(4, 26, 20)
    register_player(10, 20, 20, attacking(3))
    register_player(11, 23, 20)

    {:noreply, unspotted} = AiHandler.handle_ai_tick(%{summon(2) | target_ref: {:mob, 4}})
    assert unspotted.target_ref == {:mob, 4}

    {:noreply, spotted} = AiHandler.handle_ai_tick(%{summon(2) | spotted_by: MapSet.new([11])})
    assert spotted.target_ref == {:mob, 3}
  end

  test "an owner attacking an Ice Wall makes the summon take it" do
    cell_id = SkillUnitId.first()
    place_ice_wall(cell_id, 24, 20)
    register_player(10, 20, 20, attacking(cell_id))

    assert {:halt, %{target_ref: {:skill_unit, ^cell_id}, last_linktime: 1_000}} =
             Slaves.process(summon(2), 1_000)
  end

  test "an owner's cast at a trap is taken only while the summon has no current skill" do
    cell_id = SkillUnitId.first()
    place_land_mine(cell_id, 24, 20)
    register_player(10, 20, 20, %{casting: %{target: {:unit, cell_id}}})
    summon = %{summon(2) | last_linktime: 500}
    after_bash = %{summon | last_skill_id: 5}

    assert {:cont, %{target_ref: nil, last_linktime: 500}} = Slaves.process(after_bash, 1_500)

    assert {:halt, %{target_ref: {:skill_unit, ^cell_id}, last_linktime: 1_500}} =
             Slaves.process(summon, 1_500)
  end

  test "an owner's attack target that is a trap is taken even after the summon used a skill that may not hit traps" do
    cell_id = SkillUnitId.first()
    place_land_mine(cell_id, 24, 20)
    register_player(10, 20, 20, attacking(cell_id))
    after_bash = %{summon(2) | last_skill_id: 5}

    assert {:halt, %{target_ref: {:skill_unit, ^cell_id}}} = Slaves.process(after_bash, 1_000)
  end

  test "an owner's cast at an Ice Wall makes the summon take it" do
    cell_id = SkillUnitId.first()
    place_ice_wall(cell_id, 24, 20)
    register_player(10, 20, 20, %{casting: %{target: {:unit, cell_id}}})

    assert {:halt, %{target_ref: {:skill_unit, ^cell_id}, last_linktime: 1_000}} =
             Slaves.process(summon(2), 1_000)
  end

  test "a summon that cannot attack takes no cell" do
    cell_id = SkillUnitId.first()
    place_ice_wall(cell_id, 24, 20)
    sphere = %{summon(2, 1142) | summon_kind: :sphere}

    register_player(10, 20, 20, attacking(cell_id))
    assert {:cont, %{target_ref: nil, last_linktime: 1_000}} = Slaves.process(sphere, 1_000)

    register_player(10, 20, 20, %{casting: %{target: {:unit, cell_id}}})
    assert {:cont, %{target_ref: nil, last_linktime: 1_000}} = Slaves.process(sphere, 1_000)
  end

  test "a slave takes its monster master's cell attack target" do
    cell_id = SkillUnitId.first()
    place_ice_wall(cell_id, 24, 20)
    register_mob(3, 21, 22)
    {:ok, {MobState, master, _pid}} = UnitRegistry.get_unit(:mob, 3)
    slave = %{summon(2) | owner_player_id: nil, summon_kind: nil, master_id: 3}

    for field <- [:attack_target, :chase_target, :target_ref] do
      :ok = UnitRegistry.update_unit_state(:mob, 3, %{master | field => {:skill_unit, cell_id}})
      assert {:halt, %{target_ref: {:skill_unit, ^cell_id}}} = Slaves.process(slave, 1_000)
    end

    :ok = Storage.delete_cell(cell_id)
    assert {:cont, %{target_ref: nil, last_linktime: 0}} = Slaves.process(slave, 1_000)
  end

  test "a slave ignores its monster master's single counter swing and takes the master's own target" do
    stub(Combat, :execute_mob_attack, fn _state, _target -> :ok end)
    register_player(11, 26, 20)
    register_player(12, 22, 20)
    register_mob(3, 21, 20)
    {:ok, {MobState, master, _pid}} = UnitRegistry.get_unit(:mob, 3)
    countered = AIStateMachine.attack_once(%{master | target_ref: {:player, 11}}, {:player, 12})
    :ok = UnitRegistry.update_unit_state(:mob, 3, countered)
    slave = %{summon(2) | owner_player_id: nil, summon_kind: nil, master_id: 3}

    assert countered.attack_target == {:player, 12}
    assert {:halt, %{target_ref: {:player, 11}}} = Slaves.process(slave, 1_000)
  end

  test "a slave keeps its random-target master's attack when the master's counter finds no target" do
    register_player(11, 26, 20)
    register_player(12, 22, 20, %{action_state: :dead})
    register_player(13, 30, 20)
    register_mob(3, 21, 20)
    {:ok, {MobState, master, _pid}} = UnitRegistry.get_unit(:mob, 3)
    random_target = MobMode.mask([:random_target | MobState.modes(master)])

    attacking =
      %{
        master
        | target_ref: {:player, 13},
          calculated: %{master.calculated | mode: random_target}
      }
      |> MobState.set_attack_target({:player, 11})

    :ok =
      UnitRegistry.update_unit_state(
        :mob,
        3,
        AIStateMachine.attack_once(attacking, {:player, 12})
      )

    slave = %{summon(2) | owner_player_id: nil, summon_kind: nil, master_id: 3}

    assert {:halt, %{target_ref: {:player, 11}}} = Slaves.process(slave, 1_000)
  end

  test "a slave ignores the chase its monster master was on once the master counters another unit" do
    stub(Combat, :execute_mob_attack, fn _state, _target -> :ok end)
    register_player(11, 26, 20)
    register_player(12, 22, 20)
    register_mob(3, 21, 20)
    {:ok, {MobState, master, _pid}} = UnitRegistry.get_unit(:mob, 3)
    retargeted = %{master | target_ref: {:player, 12}, chase_target: {:player, 11}}
    countered = AIStateMachine.attack_once(retargeted, {:player, 12})
    :ok = UnitRegistry.update_unit_state(:mob, 3, countered)
    slave = %{summon(2) | owner_player_id: nil, summon_kind: nil, master_id: 3}

    assert countered.chase_target == {:player, 11}
    assert {:halt, %{target_ref: {:player, 12}}} = Slaves.process(slave, 1_000)
  end

  test "a monster master whose walk reaches its chase after a counter stops without attacking it" do
    register_player(11, 22, 20)
    register_player(12, 20, 20)
    register_mob(3, 21, 20)
    {:ok, {MobState, master, _pid}} = UnitRegistry.get_unit(:mob, 3)

    delayed = %{
      master
      | target_ref: {:player, 12},
        chase_target: {:player, 11},
        attack_delay_until: System.system_time(:millisecond) + 10_000
    }

    countered = AIStateMachine.attack_once(delayed, {:player, 12})
    {action, stepped} = AIStateMachine.walk_chase(countered, true, false)
    :ok = UnitRegistry.update_unit_state(:mob, 3, stepped)
    slave = %{summon(2) | owner_player_id: nil, summon_kind: nil, master_id: 3}

    assert action == :stop
    assert stepped.attack_target == {:player, 12}
    assert {:halt, %{target_ref: {:player, 12}}} = Slaves.process(slave, 1_000)
  end

  test "a monster's counter swung at once leaves no attack timer armed" do
    parent = self()

    stub(Combat, :execute_mob_attack, fn _state, target ->
      send(parent, {:swing, target})
      :ok
    end)

    register_player(12, 22, 20)
    register_mob(3, 21, 20)
    {:ok, {MobState, master, _pid}} = UnitRegistry.get_unit(:mob, 3)

    {:noreply, countered} =
      AiHandler.handle_attack_intent(%{master | target_ref: {:player, 12}}, {:player, 12})

    assert_received {:swing, {:player, 12}}
    refute MobState.attacking?(countered)
  end

  test "a monster's counter waiting for its attack delay arms the attack timer" do
    register_player(12, 22, 20)
    register_mob(3, 21, 20)
    {:ok, {MobState, master, _pid}} = UnitRegistry.get_unit(:mob, 3)
    ready_at = System.system_time(:millisecond) + 20

    {:noreply, _countered} =
      AiHandler.handle_attack_intent(%{master | attack_delay_until: ready_at}, {:player, 12})

    assert_receive {:ai, {:attack_timer, ^ready_at}}
  end

  defp attacking(target_id),
    do: %{
      action_state: :attacking,
      combat_target_id: target_id,
      combat_action_type: 7,
      continuous_attack_timer: make_ref()
    }

  defp player(id, x, y, attrs) do
    %{character_id: id, map_name: @map, x: x, y: y, stats: %{combat_stats: %CombatStats{}}}
    |> Map.merge(attrs)
    |> PlayerStateFixture.build()
  end

  defp register_player(id, x, y, attrs \\ %{}) do
    UnitRegistry.register_unit(:player, id, PlayerState, player(id, x, y, attrs), self())
    SpatialIndex.add_unit(:player, id, x, y, @map)
  end

  defp register_mob(id, x, y) do
    {:ok, data} = Mobs.by_id(1002)
    spawn = %MobSpawn{mob: 1002, amount: 1, respawn_time: 0, spawn_area: %SpawnArea{x: x, y: y}}
    mob = MobState.new(id, data, spawn, @map, x, y)
    UnitRegistry.register_unit(:mob, id, MobState, mob, self())
    SpatialIndex.add_unit(:mob, id, x, y, @map)
  end

  defp place_ice_wall(cell_id, x, y) do
    :ok =
      Storage.insert(%Group{
        group_id: cell_id,
        skill_id: 87,
        skill_name: :wz_icewall,
        caster_type: :player,
        caster_id: 10,
        map_name: @map,
        cells: [{x, y}]
      })

    {:ok, cell} =
      Cell.new(%{
        cell_id: cell_id,
        group_id: cell_id,
        map_name: @map,
        x: x,
        y: y,
        hp: 400,
        max_hp: 400,
        flags: [:targetable, :blocks_movement, :icewall]
      })

    :ok = Storage.insert_cell(cell)
    :ok = UnitRegistry.register_skill_unit(cell, self())
    SpatialIndex.add_unit(:skill_unit, cell_id, x, y, @map)
  end

  defp place_land_mine(cell_id, x, y) do
    group = %Group{
      group_id: cell_id,
      skill_id: 116,
      skill_name: :ht_landmine,
      caster_type: :player,
      caster_id: 10,
      map_name: @map,
      cells: [{x, y}],
      state: %{trap: %TrapState{phase: :armed}}
    }

    :ok = Storage.insert(group)

    attrs = %{cell_id: cell_id, group_id: cell_id, map_name: @map, x: x, y: y}
    {:ok, cell} = group |> TrapCombat.cell_attrs() |> Map.merge(attrs) |> Cell.new()
    :ok = Storage.insert_cell(cell)
    :ok = UnitRegistry.register_skill_unit(cell, self())
    SpatialIndex.add_unit(:skill_unit, cell_id, x, y, @map)
  end

  defp summon(id, mob_id \\ 1118) do
    {:ok, data} = Mobs.by_id(mob_id)

    spawn = %MobSpawn{
      mob: mob_id,
      amount: 1,
      respawn_time: 0,
      spawn_area: %SpawnArea{x: 22, y: 22}
    }

    %{
      MobState.new(id, data, spawn, @map, 22, 22)
      | owner_player_id: 10,
        summon_kind: :flora,
        last_skillcheck: nil
    }
  end
end
