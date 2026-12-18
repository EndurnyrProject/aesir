defmodule Aesir.ZoneServer.Unit.Player.Handlers.WalkStopTest do
  @moduledoc """
  Where a walk in progress stops on its cell: as a cast begins (unless the
  caster runs), as a cast ends (unless the skill is Running), and before a sit
  or stand request.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.ActionRequest
  alias Aesir.Net.MoveStop
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter, as: SkillInterpreter
  alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AlIncagi
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.PacketHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :set_mimic_from_context

  @increase_agi 29
  @free_cast 278
  @fire_wall 18

  setup do
    stub(StatusInterpreter, :can_use_skill?, fn _type, _id, _skill -> true end)
    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", MapData.new("prontera", 300, 300)})
    :ok
  end

  test "a walking player stops as its timed cast begins" do
    player = walker(%{@increase_agi => 10})

    {:noreply, casting} =
      SkillHandler.handle_use_skill(session(player), @increase_agi, 1, player.character_id)

    assert casting.game_state.casting != nil
    assert casting.game_state.movement_state == :standing
  end

  test "a Free Cast walker stops as its cast ends, before the effect" do
    stub(CharacterPersistence, :update_character, fn _id, _attrs, [async: true] -> :ok end)
    player = walker(%{@increase_agi => 10, @free_cast => 5})
    now = System.monotonic_time(:millisecond)
    token = make_ref()

    context = %{
      skill_id: @increase_agi,
      skill_level: 1,
      target: {:unit, player.character_id},
      element: :neutral,
      started_at: now,
      fixed_until: now,
      total_until: now,
      timer_ref: make_ref(),
      token: token,
      interruptible: true,
      combat_target_id: nil
    }

    {:ok, casting} = PlayerState.transition_to(player, :casting, context)
    {:ok, walking} = PlayerState.transition_to(casting, :moving)

    {:noreply, done} = SkillHandler.handle_cast_complete(session(walking), token)

    assert done.game_state.movement_state == :standing
    assert_received {:movement, :cast_walk_stopped}
    assert StatusStorage.has_status?(:player, player.character_id, :sc_increaseagi)
  end

  test "the owner hears of a cast's stop unless a walk it asked for since is under way" do
    stub(CharacterPersistence, :update_position, fn _id, _x, _y, _map, _opts -> :ok end)
    standing = %{walker(%{}) | movement_state: :standing, walk_path: []}
    walking = walker(%{})

    MovementHandler.handle_cast_walk_stopped(session(walking))
    refute_received {:send, :gameplay, {:move_stop, %MoveStop{}}}

    MovementHandler.handle_cast_walk_stopped(session(standing))
    assert_received {:send, :gameplay, {:move_stop, %MoveStop{x: 150, y: 150}}}
  end

  test "a cast's end gives up the attack its walk was chasing, without arriving" do
    {:ok, chasing} = PlayerState.transition_to(walker(%{}), :combat_moving)

    stopped = MovementHandler.stop_at_cast_end(chasing, AlIncagi.definition())

    assert {stopped.movement_state, stopped.action_state} == {:standing, :idle}
    assert_received {:movement, :cast_walk_stopped}
    refute_received {:movement, :movement_completed}
  end

  test "a runner's timed ground cast stops the run as it begins; a self cast does not" do
    ground = runner(%{@fire_wall => 1})
    targeted = runner(%{@increase_agi => 10})

    {:noreply, walled} =
      SkillHandler.handle_use_skill_ground(session(ground), @fire_wall, 1, 152, 150)

    {:noreply, agi} =
      SkillHandler.handle_use_skill(session(targeted), @increase_agi, 1, targeted.character_id)

    assert {walled.game_state.casting.skill_id, walled.game_state.movement_state} ==
             {@fire_wall, :standing}

    refute StatusStorage.has_status?(:player, ground.character_id, :sc_run)

    assert {agi.game_state.casting.skill_id, agi.game_state.movement_state} ==
             {@increase_agi, :moving}

    assert StatusStorage.has_status?(:player, targeted.character_id, :sc_run)
  end

  test "a runner's ground item cast stops the run only once its own checks pass" do
    claim = fn caster -> {:ok, caster} end
    refused = runner(%{})
    begun = runner(%{})

    assert {:error, :out_of_range, kept, :after_start} =
             SkillInterpreter.begin_item_cast(
               refused,
               @fire_wall,
               1,
               {:ground, 190, 150},
               claim,
               false
             )

    assert {:casting, cast, _info} =
             SkillInterpreter.begin_item_cast(
               begun,
               @fire_wall,
               1,
               {:ground, 152, 150},
               claim,
               false
             )

    assert kept.movement_state == :moving
    assert StatusStorage.has_status?(:player, refused.character_id, :sc_run)
    assert cast.movement_state == :standing
    refute StatusStorage.has_status?(:player, begun.character_id, :sc_run)
  end

  test "a refused item cast leaves a walk toward an item, and its pickup, in place" do
    {:ok, fetching} =
      walker(%{})
      |> PlayerState.set_pickup_intent(4242)
      |> PlayerState.transition_to(:moving_to_item)

    item = %{skill_id: @fire_wall, level: 1, keep_requirement?: false}
    state = build(:session_state, game_state: fetching, pending_item_skill: item)

    # No scroll in the inventory to spend: the cast is refused.
    {:noreply, refused} = SkillHandler.handle_use_skill_ground(state, @fire_wall, 1, 152, 150)

    assert %PlayerState{
             movement_state: :moving,
             action_state: :moving_to_item,
             pickup_target_id: 4242
           } = refused.game_state
  end

  test "a walker in no run stops as any item cast begins; a runner only for the ground" do
    walking = walker(%{})
    running = runner(%{})

    assert MovementHandler.stop_at_cast_begin(walking, :self).movement_state == :standing
    assert MovementHandler.stop_at_cast_begin(running, :self).movement_state == :moving
    assert StatusStorage.has_status?(:player, running.character_id, :sc_run)
  end

  test "a forced stop ends the Running of a runner a closed cell left standing" do
    stalled = %{runner(%{}) | movement_state: :standing, walk_path: []}

    {:noreply, pushed} =
      MovementHandler.handle_displacement(session(stalled), 150, 150, "prontera", 148, 150)

    assert pushed.game_state.running != nil
    assert StatusStorage.has_status?(:player, stalled.character_id, :sc_run)

    {:noreply, stopped} = MovementHandler.handle_force_stop(pushed)

    assert stopped.game_state.running == nil
    refute StatusStorage.has_status?(:player, stalled.character_id, :sc_run)
  end

  test "a sit or stand request stops a walk first" do
    for action <- [2, 3] do
      player = walker(%{1 => 9})

      {:noreply, requested} =
        PacketHandler.handle_message(%ActionRequest{action: action}, session(player))

      assert requested.game_state.movement_state == :standing
    end
  end

  defp walker(learned, attrs \\ []) do
    player =
      build(
        :player_state,
        Keyword.merge(attrs,
          movement_state: :moving,
          walk_path: [{151, 150}, {152, 150}],
          walk_speed: 150,
          stats: %{
            combat_stats: %CombatStats{hit: 1},
            progression: %{base_level: 50, job_level: 50, learned_skills: learned}
          }
        )
      )

    # Stats as a live session holds them: calculated.
    player = %{player | stats: Calculator.calculate_stats(player.stats, player.character_id)}
    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, player.map_name)
    player
  end

  # A walker whose walk is a run driven by the Running it holds.
  defp runner(learned, attrs \\ []) do
    player = walker(learned, attrs)
    :ok = StatusStorage.apply_status(:player, player.character_id, :sc_run, val1: 7, val4: 1)
    %{generation: generation} = StatusStorage.get_status(:player, player.character_id, :sc_run)
    %{player | running: generation}
  end

  defp session(player), do: build(:session_state, game_state: player)
end
