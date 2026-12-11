defmodule Aesir.ZoneServer.Integration.PlayerSummonAllegianceIntegrationTest do
  @moduledoc """
  A player's plant fights for its owner across sessions: it picks and strikes
  an aggressive monster, the monster credits the owner and turns on the owner,
  and the plant dies with no killer once its owner leaves the world while
  another player keeps it spotted.
  """

  use Aesir.ZoneServer.IntegrationCase

  @moduletag :capture_log

  import Aesir.Factory, only: [insert: 2]
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]

  alias Aesir.Net.GroundSkillCast
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Unit.Inventory.Persistence
  alias Aesir.ZoneServer.Unit.Lifecycle
  alias Aesir.ZoneServer.Unit.Lifecycle.Event
  alias Aesir.ZoneServer.Unit.Mob.MobState

  # Training ground: no town restriction on summons and no monster spawns.
  @map "new_zone01"
  @cannibalize 232
  @plant_bottle 7_137

  setup :set_mimic_from_context
  setup :disable_delay

  setup do
    {:ok, _coordinator} = start_per_test_map(@map)
    stub(HitCalculations, :calculate_hit_result, fn _attacker, _defender -> :hit end)
    :ok
  end

  test "a Flora strikes a monster for its owner and dies once its owner logs out" do
    owner = start_alchemist({53, 111})
    # Nearer to the monster than the owner: an ordinary search would pick it,
    # so only retaliation explains the monster turning on the owner.
    bystander = start_player_session(map_name: @map, position: {59, 111})
    on_exit(fn -> end_player_session(bystander) end)

    monster =
      start_mob_session(
        map_name: @map,
        position: {57, 111},
        max_hp: 10_000,
        atk: 1,
        atk2: 1,
        modes: [:can_move, :can_attack, :aggressive]
      )

    on_exit(fn -> end_mob_session(monster) end)
    owner_id = owner.character.id

    simulate_incoming_message(owner.pid, %GroundSkillCast{
      skill_id: @cannibalize,
      level: 1,
      x: 55,
      y: 111
    })

    assert_eventually(fn -> owned_flora(owner_id) != nil end, 5_000)
    {flora_id, flora_pid} = owned_flora(owner_id)

    assert_eventually(fn -> get_mob_state(monster.pid).hp < 10_000 end, 5_000)
    struck = get_mob_state(monster.pid)
    assert MobState.damage_log(struck) == [{owner_id, 10_000 - struck.hp}]
    assert get_mob_state(flora_pid).target_ref == {:mob, monster.unit_id}

    assert_eventually(fn -> get_mob_state(monster.pid).target_ref == {:player, owner_id} end)

    :ok = Lifecycle.subscribe()
    flora_down = Process.monitor(flora_pid)
    end_player_session(owner)

    assert_receive {:unit_lifecycle,
                    %Event{
                      unit_type: :mob,
                      unit_id: ^flora_id,
                      reason: :death,
                      kill_credit: %{attacker: nil, character_id: nil}
                    }},
                   5_000

    assert_receive {:DOWN, ^flora_down, :process, ^flora_pid, :normal}, 5_000
    assert_eventually(fn -> UnitRegistry.get_unit(:mob, flora_id) == {:error, :not_found} end)
    # The monster outlives the plant: the plant died of its owner's absence, not in the fight.
    assert get_mob_state(monster.pid).hp > 0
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
        learned_skills: %{Integer.to_string(@cannibalize) => 1}
      )

    {:ok, _bottle} = Persistence.insert_item(character.id, %{nameid: @plant_bottle, amount: 1})
    session = start_player_session(character: character, map_name: @map, position: position)
    on_exit(fn -> end_player_session(session) end)
    session
  end

  defp owned_flora(owner_id) do
    :mob
    |> SpatialIndex.get_units_in_area(@map, 40, 100, 70, 120)
    |> Enum.find_value(fn id ->
      case UnitRegistry.get_unit(:mob, id) do
        {:ok, {_module, %MobState{owner_player_id: ^owner_id}, pid}} -> {id, pid}
        _other -> nil
      end
    end)
  end
end
