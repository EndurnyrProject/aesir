defmodule Aesir.ZoneServer.Integration.MobSkillUnitTargetIntegrationTest do
  @moduledoc """
  A player's plant joins its owner's attack on an Ice Wall across sessions: the
  plant takes the wall cell its owner keeps attacking, swings at it, and the
  wall loses HP only to the owner's hits.
  """

  use Aesir.ZoneServer.IntegrationCase

  @moduletag :capture_log

  import Aesir.Factory, only: [insert: 2]
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]

  alias Aesir.Net.ActionRequest
  alias Aesir.Net.DamageDealt
  alias Aesir.Net.GroundSkillCast
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Unit.Inventory.Persistence
  alias Aesir.ZoneServer.Unit.Mob.MobState

  # Training ground: no town restriction on summons and no monster spawns.
  @map "new_zone01"
  @ice_wall 87
  @cannibalize 232
  @plant_bottle 7_137
  @wall {57, 111}

  setup :set_mimic_from_context
  setup :disable_delay

  # The wall loses 50 HP on each manager pass; a manager that never passes keeps
  # its HP down to the hits alone.
  setup do
    stop_supervised!({:integration_default, Manager})

    manager =
      start_supervised!({Manager, name: nil, schedule_tick: fn _pid, _interval -> make_ref() end})

    Process.put({Manager, :server}, manager)
    {:ok, _coordinator} = start_per_test_map(@map)
    stub(HitCalculations, :calculate_hit_result, fn _attacker, _defender -> :hit end)
    :ok
  end

  test "a plant swings at the Ice Wall its owner attacks and the wall loses HP only to the owner" do
    owner = start_alchemist({56, 111})
    owner_id = owner.character.id

    simulate_incoming_message(owner.pid, %GroundSkillCast{
      skill_id: @ice_wall,
      level: 10,
      x: elem(@wall, 0),
      y: elem(@wall, 1)
    })

    assert_eventually(fn -> wall_cell() != nil end)
    wall = wall_cell()

    simulate_incoming_message(owner.pid, %GroundSkillCast{
      skill_id: @cannibalize,
      level: 1,
      x: 54,
      y: 111
    })

    assert_eventually(fn -> owned_plant(owner_id) != nil end, 5_000)
    {plant_id, plant_pid} = owned_plant(owner_id)

    simulate_incoming_message(owner.pid, %ActionRequest{target_id: wall.cell_id, action: 7})

    assert_eventually(
      fn -> get_mob_state(plant_pid).target_ref == {:skill_unit, wall.cell_id} end,
      5_000
    )

    swings = swings_until_plant(wall.cell_id, plant_id, [])
    assert %DamageDealt{src_id: ^plant_id, damage: plant_damage} = List.last(swings)
    assert plant_damage > 0

    PlayerSession.stop_attack(owner.pid)
    _stopped = PlayerSession.get_state(owner.pid)
    _delivered = PlayerSession.get_state(owner.pid)
    _plant_delivered = get_mob_state(plant_pid)

    owner_damage =
      swings
      |> Enum.filter(&(&1.src_id == owner_id))
      |> Kernel.++(later_swings(owner_id, wall.cell_id, []))
      |> Enum.map(& &1.damage)
      |> Enum.sum()

    assert owner_damage > 0
    assert Storage.get_cell(wall.cell_id).hp == wall.max_hp - owner_damage
  end

  defp start_alchemist(position) do
    character =
      insert(:character,
        class: 18,
        base_level: 50,
        job_level: 40,
        dex: 99,
        int: 99,
        hp: 5_000,
        max_hp: 5_000,
        sp: 500,
        max_sp: 500,
        learned_skills: %{
          Integer.to_string(@cannibalize) => 1,
          Integer.to_string(@ice_wall) => 10
        }
      )

    {:ok, _bottle} = Persistence.insert_item(character.id, %{nameid: @plant_bottle, amount: 1})
    session = start_player_session(character: character, map_name: @map, position: position)
    on_exit(fn -> end_player_session(session) end)
    session
  end

  defp wall_cell do
    {x, y} = @wall

    @map
    |> Storage.get_groups_at_cell(x, y)
    |> Enum.find_value(fn
      %Group{skill_id: @ice_wall, group_id: group_id} ->
        group_id |> Storage.get_cells_by_group() |> Enum.find(&({&1.x, &1.y} == @wall))

      _other ->
        nil
    end)
  end

  defp owned_plant(owner_id) do
    :mob
    |> SpatialIndex.get_units_in_area(@map, 40, 100, 70, 120)
    |> Enum.find_value(fn id ->
      case UnitRegistry.get_unit(:mob, id) do
        {:ok, {_module, %MobState{owner_player_id: ^owner_id}, pid}} -> {id, pid}
        _other -> nil
      end
    end)
  end

  # Every swing shown at the cell, in order, up to and including the plant's first.
  defp swings_until_plant(cell_id, plant_id, seen) do
    receive do
      {:packet_sent, %DamageDealt{target_id: ^cell_id, src_id: ^plant_id} = swing, _channel} ->
        Enum.reverse([swing | seen])

      {:packet_sent, %DamageDealt{target_id: ^cell_id} = swing, _channel} ->
        swings_until_plant(cell_id, plant_id, [swing | seen])
    after
      5_000 -> flunk("the plant never swung at the wall")
    end
  end

  defp later_swings(owner_id, cell_id, seen) do
    receive do
      {:packet_sent, %DamageDealt{target_id: ^cell_id, src_id: ^owner_id} = swing, _channel} ->
        later_swings(owner_id, cell_id, [swing | seen])
    after
      100 -> Enum.reverse(seen)
    end
  end
end
