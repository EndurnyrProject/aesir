defmodule Aesir.ZoneServer.Unit.Player.Handlers.MovementHandlerTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :capture_log

  alias Aesir.Commons.Models.Character
  alias Aesir.Net.CastCancel
  alias Aesir.Net.MoveRequest
  alias Aesir.Net.MoveStop
  alias Aesir.Net.SelfMove
  alias Aesir.Net.SnapshotEntity
  alias Aesir.Net.UnitDespawn
  alias Aesir.Net.UnitSpawn
  alias Aesir.ZoneServer.Factory
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Mmo.MobManagement.MobDefinition
  alias Aesir.ZoneServer.Mmo.Skill.Unit, as: SkillUnit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager, as: SkillUnitManager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.StatusDisplay
  alias Aesir.ZoneServer.Npc.Warp
  alias Aesir.ZoneServer.Npc.Warps
  alias Aesir.ZoneServer.Pathfinding
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.ConfusedWalk
  alias Aesir.ZoneServer.Unit.HitStop
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Movement
  alias Aesir.ZoneServer.Unit.Player.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.PacketHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatusManager
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SnapshotBuilder
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @move_block 0x001

  setup :set_mimic_from_context

  setup do
    stub(MapCache, :get, fn "prontera" -> {:ok, %{width: 200, height: 200}} end)
    stub(Cell, :traversable?, fn "prontera", _x, _y -> true end)
    stub(Cell, :step_traversable?, fn "prontera", _from, _to -> true end)
    stub(Pathfinding, :walk_path, fn _map, {50, 50}, {51, 50} -> {:ok, [{50, 50}, {51, 50}]} end)
    stub(SpatialIndex, :get_visible_players, fn _ -> [] end)
    stub(Broadcast, :to_player, fn _, _ -> :ok end)
    stub(Broadcast, :to_players, fn _, _, _ -> :ok end)
    stub(Broadcast, :to_in_range, fn _, _, _, _, _, _ -> :ok end)
    stub(Warps, :for_map, fn _ -> :error end)

    stub(StatusDisplay, :spawn_state, fn _type, _id ->
      %{body_state: 0, health_state: 0, effect_state: 0, virtue: 0}
    end)

    stub(StatusDisplay, :active_icons, fn _type, _id -> [] end)
    stub(Interpreter, :can_move?, fn _type, _id -> true end)

    stub(Interpreter, :on_movement_intent, fn _type, _id, _position ->
      :unchanged
    end)

    stub(StatusManager, :recalculate_after_status_change, fn state -> state end)
    stub(SkillUnit, :in_range, fn _map, _x, _y, _range, _observer_id, _party_id -> [] end)
    stub(Storage, :get_groups_at_cell, fn _map, _x, _y -> [] end)

    stub(SkillUnitManager, :sync_view, fn _observer_id, _enter_ids, _leave_ids ->
      MapSet.new()
    end)

    :ok
  end

  describe "handle_request_move/4" do
    test "a reachable walk is silently refused while a cast is in flight" do
      test_pid = self()
      stub(Broadcast, :to_player, fn 1, packet -> send(test_pid, {:to_player, packet}) end)

      state = casting_state()

      assert {:noreply, ^state} = MovementHandler.handle_walk_request(state, 51, 50)
      assert is_integer(Process.read_timer(state.game_state.casting.timer_ref))
      refute_received {:to_player, %CastCancel{}}
      refute_received {:send, :gameplay, _}
    end

    test "sends the mover a SelfMove on the gameplay channel" do
      {:noreply, new_state} = MovementHandler.handle_request_move(idle_state(), 51, 50)

      assert new_state.game_state.movement_state == :moving

      assert_received {:send, :gameplay,
                       {:self_move, %SelfMove{src_x: 50, src_y: 50, dst_x: 51, dst_y: 50}}}
    end

    test "walks the full per-cell path and delays the first tick by one step" do
      stub(Pathfinding, :walk_path, fn _map, {50, 50}, {54, 50} ->
        {:ok, [{51, 50}, {52, 50}, {53, 50}, {54, 50}]}
      end)

      {:noreply, new_state} = MovementHandler.handle_request_move(idle_state(), 54, 50)

      # A collapsed straight segment would cross at many times walk speed; the
      # stepper must consume every cell, one step delay at a time.
      assert new_state.game_state.walk_path == [{51, 50}, {52, 50}, {53, 50}, {54, 50}]

      # The first tick lands after the first step's cost (150ms at base speed),
      # never immediately: stepping at schedule time would lead the client.
      refute_receive {:timeout, _timer, {:movement, :movement_tick}}, 50
      assert_receive {:timeout, _timer, {:movement, :movement_tick}}, 300
    end

    test "dispatches once at the committed cell after validating the command" do
      expect(Interpreter, :on_movement_intent, fn :player, 1, position ->
        assert position == %{map: "prontera", x: 50, y: 50}
        :unchanged
      end)

      {:noreply, new_state} = MovementHandler.handle_request_move(idle_state(), 51, 50)

      stub(Movement, :set_position, fn _type, _id, _state, _map -> :ok end)
      stub(SpatialIndex, :get_players_in_range, fn _, _, _, _ -> [] end)
      stub(SpatialIndex, :get_units_in_range, fn :mob, _, _, _, _ -> [] end)

      {:noreply, _stepped_state} = MovementHandler.handle_movement_tick(new_state)
    end

    test "recalculates once through the owner when movement intent changes a status" do
      expect(Interpreter, :on_movement_intent, fn :player,
                                                  1,
                                                  %{
                                                    map: "prontera",
                                                    x: 50,
                                                    y: 50
                                                  } ->
        :changed
      end)

      expect(StatusManager, :recalculate_after_status_change, fn state ->
        send(self(), :movement_status_recalculated)
        state
      end)

      {:noreply, _new_state} = MovementHandler.handle_request_move(idle_state(), 51, 50)

      assert_received :movement_status_recalculated
    end

    test "invalid path commands do not dispatch movement intent" do
      stub(Pathfinding, :walk_path, fn _map, _from, _to -> {:error, :no_path} end)
      reject(&Interpreter.on_movement_intent/3)

      {:noreply, new_state} = MovementHandler.handle_request_move(idle_state(), 51, 50)

      assert new_state.game_state.movement_state == :standing
    end

    test "does not broadcast a movement UnitSpawn to nearby players" do
      # Movement now reaches observers via per-map delta snapshots
      # (see Map.CoordinatorFlushTest), not a reliable UnitSpawn{moving: true}.
      test_pid = self()
      stub(SpatialIndex, :get_visible_players, fn 1 -> [2] end)

      stub(Broadcast, :to_players, fn ids, packet, _opts ->
        send(test_pid, {:broadcast, ids, packet})
      end)

      {:noreply, _new_state} = MovementHandler.handle_request_move(idle_state(), 51, 50)

      refute_received {:broadcast, _ids, %UnitSpawn{}}
    end
  end

  describe "handle_request_move/4 status gating" do
    test "a player under a no_move status is snapped back and no path is set" do
      stub(Interpreter, :can_move?, fn :player, 1 -> false end)
      reject(&Interpreter.on_movement_intent/3)

      {:noreply, new_state} = MovementHandler.handle_request_move(idle_state(), 51, 50)

      assert new_state.game_state.movement_state == :standing
      assert new_state.game_state.walk_path == []
      assert_received {:send, :gameplay, {:move_stop, %MoveStop{gid: 1, x: 50, y: 50}}}
      refute_received {:send, :gameplay, {:self_move, %SelfMove{}}}
    end

    test "a sitting player does not walk" do
      state = put_in(idle_state().game_state.action_state, :sitting)

      {:noreply, new_state} = MovementHandler.handle_walk_request(state, 51, 50)

      assert new_state.game_state.movement_state == :standing
      assert new_state.game_state.action_state == :sitting
      refute_received {:send, :gameplay, {:self_move, %SelfMove{}}}
    end

    test "an unafflicted player moves exactly as before" do
      {:noreply, new_state} = MovementHandler.handle_request_move(idle_state(), 51, 50)

      assert new_state.game_state.movement_state == :moving
      assert_received {:send, :gameplay, {:self_move, %SelfMove{}}}
      refute_received {:send, :gameplay, {:move_stop, %MoveStop{}}}
    end
  end

  describe "handle_walk_request/3 walk delay" do
    test "a request under two seconds of walk delay is re-issued when the delay ends" do
      mono = System.monotonic_time(:millisecond)
      state = put_in(idle_state().game_state.walk_delay_until, mono + 30)

      {:noreply, waiting} = MovementHandler.handle_walk_request(state, 51, 50)

      assert waiting.game_state.movement_state == :standing
      refute_received {:send, :gameplay, {:move_stop, %MoveStop{}}}
      assert_receive {:movement, {:delayed_walk, 51, 50}}, 500

      {:noreply, walking} = MovementHandler.handle_delayed_walk(waiting, 51, 50)
      assert walking.game_state.movement_state == :moving
    end

    test "a delayed walk that is still delayed does nothing" do
      mono = System.monotonic_time(:millisecond)
      state = put_in(idle_state().game_state.walk_delay_until, mono + 60_000)

      {:noreply, unchanged} = MovementHandler.handle_delayed_walk(state, 51, 50)

      assert unchanged.game_state.movement_state == :standing
      refute_received {:send, :gameplay, {:move_stop, %MoveStop{}}}
    end

    test "a request two seconds or more before the delay ends is refused at once" do
      mono = System.monotonic_time(:millisecond)
      state = put_in(idle_state().game_state.walk_delay_until, mono + 2500)

      {:noreply, refused} = MovementHandler.handle_walk_request(state, 51, 50)

      assert refused.game_state.movement_state == :standing
      assert_received {:send, :gameplay, {:move_stop, %MoveStop{gid: 1, x: 50, y: 50}}}
      refute_received {:movement, {:delayed_walk, 51, 50}}
    end

    test "a request with no delay walks at once" do
      {:noreply, walking} = MovementHandler.handle_walk_request(idle_state(), 51, 50)

      assert walking.game_state.movement_state == :moving
    end

    test "a request replayed behind a parked swing is refused by the delay left at its arrival" do
      mono = System.monotonic_time(:millisecond)
      state = put_in(idle_state().game_state.walk_delay_until, mono + 1_100)

      {:noreply, refused} =
        MovementHandler.handle_walk_request(Map.put(state, :input_at, mono - 1_000), 51, 50)

      assert refused.game_state.movement_state == :standing
      assert_received {:send, :gameplay, {:move_stop, %MoveStop{}}}
      refute_received {:movement, {:delayed_walk, 51, 50}}
    end

    test "a replayed request delayed at its arrival is re-issued when the delay ends, not later" do
      mono = System.monotonic_time(:millisecond)
      state = put_in(idle_state().game_state.walk_delay_until, mono + 30)

      {:noreply, waiting} =
        MovementHandler.handle_walk_request(Map.put(state, :input_at, mono - 1_000), 51, 50)

      assert waiting.game_state.movement_state == :standing
      assert_receive {:movement, {:delayed_walk, 51, 50}}, 500
    end
  end

  describe "handle_walk_request/3 ending the attack" do
    test "a move-blocked walk with a path to its destination ends the attack" do
      state = put_in(attacking_state().game_state.action_blocks, @move_block)
      ref = state.game_state.continuous_attack_timer

      {:noreply, refused} = MovementHandler.handle_walk_request(state, 51, 50)

      assert refused.game_state.movement_state == :standing
      assert refused.game_state.combat_target_id == nil
      assert refused.game_state.action_state == :idle
      assert Process.read_timer(ref) == false
      refute_received {:send, _channel, _message}
    end

    test "a chase blocked mid-walk ends the attack and walks on as a plain walk" do
      game_state =
        character()
        |> PlayerState.new()
        |> PlayerState.set_combat_intent(2000, 7, {60, 60})

      {:ok, chasing} = PlayerState.transition_to(game_state, :combat_moving)
      chasing = %{PlayerState.set_path(chasing, [{51, 50}]) | action_blocks: @move_block}

      {:noreply, refused} =
        MovementHandler.handle_walk_request(
          %{game_state: chasing, connection_pid: self()},
          51,
          50
        )

      assert refused.game_state.movement_state == :moving
      assert refused.game_state.walk_path == [{51, 50}]
      assert refused.game_state.walk_target == nil
      assert refused.game_state.combat_target_id == nil
      assert refused.game_state.action_state == :moving
    end

    test "a move-blocked walk to an unreachable destination keeps the attack" do
      stub(Pathfinding, :walk_path, fn _map, {50, 50}, {90, 90} -> {:error, :no_path} end)
      state = put_in(attacking_state().game_state.action_blocks, @move_block)
      ref = state.game_state.continuous_attack_timer

      {:noreply, refused} = MovementHandler.handle_walk_request(state, 90, 90)

      assert refused.game_state.combat_target_id == 2000
      assert refused.game_state.action_state == :attacking
      assert is_integer(Process.read_timer(ref))
    end

    test "an accepted walk ends the attack and walks as a plain move" do
      state = attacking_state()
      ref = state.game_state.continuous_attack_timer

      {:noreply, walking} = MovementHandler.handle_walk_request(state, 51, 50)

      assert walking.game_state.movement_state == :moving
      assert walking.game_state.action_state == :moving
      assert walking.game_state.combat_target_id == nil
      assert Process.read_timer(ref) == false
    end

    test "an unreachable walk under a short walk delay is never re-issued and keeps the attack" do
      stub(Pathfinding, :walk_path, fn _map, {50, 50}, {90, 90} -> {:error, :no_path} end)
      mono = System.monotonic_time(:millisecond)
      state = put_in(attacking_state().game_state.walk_delay_until, mono + 30)
      ref = state.game_state.continuous_attack_timer

      assert MovementHandler.handle_walk_request(state, 90, 90) == {:noreply, state}
      refute_receive {:movement, {:delayed_walk, 90, 90}}, 150
      assert is_integer(Process.read_timer(ref))
    end

    test "a walk under a short walk delay ends the attack and is re-issued when the delay ends" do
      mono = System.monotonic_time(:millisecond)
      state = put_in(attacking_state().game_state.walk_delay_until, mono + 30)
      ref = state.game_state.continuous_attack_timer

      {:noreply, waiting} = MovementHandler.handle_walk_request(state, 51, 50)

      assert waiting.game_state.movement_state == :standing
      assert waiting.game_state.combat_target_id == nil
      assert waiting.game_state.action_state == :idle
      assert Process.read_timer(ref) == false
      assert_receive {:movement, {:delayed_walk, 51, 50}}, 500
    end

    test "a walk refused by a status ends the attack" do
      stub(Interpreter, :can_move?, fn :player, 1 -> false end)
      state = attacking_state()
      ref = state.game_state.continuous_attack_timer

      {:noreply, refused} = MovementHandler.handle_walk_request(state, 51, 50)

      assert refused.game_state.movement_state == :standing
      assert refused.game_state.combat_target_id == nil
      assert refused.game_state.action_state == :idle
      assert Process.read_timer(ref) == false
      assert_received {:send, :gameplay, {:move_stop, %MoveStop{gid: 1, x: 50, y: 50}}}
    end
  end

  describe "handle_request_move/4 combat disengage" do
    test "a manual move cancels a locked auto-attack loop and clears the timer" do
      stub(Pathfinding, :walk_path, fn _map, _from, _to ->
        {:ok, [{50, 50}, {55, 55}, {60, 60}]}
      end)

      ref = Process.send_after(self(), {:auto_attack, 2000}, 60_000)

      game_state =
        character()
        |> PlayerState.new()
        |> PlayerState.set_combat_intent(2000, 7, {60, 60})

      {:ok, attacking} = PlayerState.transition_to(game_state, :attacking)
      attacking = PlayerState.set_continuous_timer(attacking, ref)
      state = %{game_state: attacking, connection_pid: self()}

      {:noreply, new_state} = MovementHandler.handle_request_move(state, 60, 60)

      assert Process.read_timer(ref) == false
      assert new_state.game_state.continuous_attack_timer == nil
      assert new_state.game_state.combat_target_id == nil
      assert new_state.game_state.action_state == :moving
      refute_received {:auto_attack, _}
    end
  end

  describe "handle_request_move/4 walk request rules" do
    test "a confused player walks to the random cell instead" do
      stub(ConfusedWalk, :destination, fn :player, 1, "prontera", {50, 50}, {51, 50} ->
        {53, 52}
      end)

      stub(Pathfinding, :walk_path, fn _map, {50, 50}, {51, 50} -> {:ok, [{51, 50}]} end)

      stub(Pathfinding, :rewalk_path, fn _map, {50, 50}, {53, 52} ->
        {:ok, [{51, 51}, {52, 52}, {53, 52}]}
      end)

      {:noreply, new_state} = MovementHandler.handle_request_move(idle_state(), 51, 50)

      assert new_state.game_state.walk_path == [{51, 51}, {52, 52}, {53, 52}]
    end

    test "a random cell with no path starts no walk but still stops the attack" do
      stub(ConfusedWalk, :destination, fn :player, 1, "prontera", {50, 50}, {60, 60} ->
        {53, 52}
      end)

      stub(Pathfinding, :walk_path, fn _map, {50, 50}, {60, 60} -> {:ok, [{51, 51}, {60, 60}]} end)

      stub(Pathfinding, :rewalk_path, fn _map, {50, 50}, {53, 52} -> {:error, :no_path} end)

      {:noreply, new_state} = MovementHandler.handle_request_move(attacking_state(), 60, 60)

      assert new_state.game_state.movement_state == :standing
      assert new_state.game_state.combat_target_id == nil
      assert new_state.game_state.continuous_attack_timer == nil
      assert new_state.game_state.action_state == :idle
    end

    test "the random cell is refused only by the 14-step rule, not the 17-step one" do
      far = for x <- 51..74, do: {x, 50}

      stub(ConfusedWalk, :destination, fn :player, 1, "prontera", {50, 50}, {67, 67} ->
        {74, 50}
      end)

      stub(Pathfinding, :walk_path, fn _map, {50, 50}, {67, 67} -> {:ok, [{51, 51}]} end)
      stub(Pathfinding, :rewalk_path, fn _map, {50, 50}, {74, 50} -> {:ok, far} end)

      {:noreply, new_state} = MovementHandler.handle_request_move(idle_state(), 67, 67)

      assert new_state.game_state.walk_path == far
    end

    test "a request for the player's own cell stops the attack without walking" do
      stub(Pathfinding, :walk_path, fn _map, {50, 50}, {50, 50} -> {:ok, []} end)

      {:noreply, new_state} = MovementHandler.handle_request_move(attacking_state(), 50, 50)

      assert new_state.game_state.movement_state == :standing
      assert new_state.game_state.combat_target_id == nil
      assert new_state.game_state.action_state == :idle
    end

    test "a confused player's request for its own cell walks to the random cell" do
      stub(ConfusedWalk, :destination, fn :player, 1, "prontera", {50, 50}, {50, 50} ->
        {51, 50}
      end)

      stub(Pathfinding, :walk_path, fn _map, {50, 50}, {50, 50} -> {:ok, []} end)
      stub(Pathfinding, :rewalk_path, fn _map, {50, 50}, {51, 50} -> {:ok, [{51, 50}]} end)

      {:noreply, new_state} = MovementHandler.handle_request_move(idle_state(), 50, 50)

      assert new_state.game_state.walk_path == [{51, 50}]
    end
  end

  describe "walk step chain" do
    setup do
      stub(Movement, :set_position, fn _type, _id, _state, _map -> :ok end)
      stub(SpatialIndex, :get_players_in_range, fn _, _, _, _ -> [] end)
      stub(SpatialIndex, :get_units_in_range, fn :mob, _, _, _, _ -> [] end)

      paths = fn
        _map, {50, 50}, {52, 50} -> {:ok, [{51, 50}, {52, 50}]}
        _map, {50, 50}, {51, 50} -> {:ok, [{51, 50}]}
        _map, {50, 50}, {51, 52} -> {:ok, [{50, 51}, {51, 52}]}
        _map, {51, 50}, {51, 52} -> {:ok, [{51, 51}, {51, 52}]}
        _map, {51, 50}, {60, 60} -> {:error, :no_path}
        _map, {50, 50}, {60, 60} -> {:ok, [{51, 51}, {60, 60}]}
      end

      stub(Pathfinding, :walk_path, paths)
      stub(Pathfinding, :rewalk_path, paths)

      :ok
    end

    defp step_timer(state), do: elem(state.game_state.pending_step, 2)

    test "a stopped walk's step does not move the player's next walk" do
      {:noreply, walking} = MovementHandler.handle_request_move(idle_state(), 52, 50)
      {:noreply, stopped} = MovementHandler.handle_force_stop_movement(walking)
      {:noreply, rewalking} = MovementHandler.handle_request_move(stopped, 51, 50)

      {:noreply, stale} = MovementHandler.handle_step(step_timer(walking), rewalking)

      assert {stale.game_state.x, stale.game_state.y} == {50, 50}
      assert stale.game_state.pending_step == rewalking.game_state.pending_step

      {:noreply, stepped} = MovementHandler.handle_step(step_timer(rewalking), rewalking)

      assert {stepped.game_state.x, stepped.game_state.y} == {51, 50}
    end

    test "a re-click while walking redirects at the next cell without a second step chain" do
      {:noreply, walking} = MovementHandler.handle_request_move(idle_state(), 52, 50)
      first_timer = step_timer(walking)
      assert_received {:send, :gameplay, {:self_move, %SelfMove{dst_x: 52, dst_y: 50}}}

      {:noreply, redirected} = MovementHandler.handle_request_move(walking, 51, 52)

      assert redirected.game_state.pending_step == walking.game_state.pending_step
      assert redirected.game_state.walk_path == [{51, 50}, {52, 50}]
      refute_received {:send, :gameplay, {:self_move, %SelfMove{}}}

      assert_receive {:timeout, ^first_timer, {:movement, :movement_tick}}, 300
      refute_receive {:timeout, _timer, {:movement, :movement_tick}}, 200

      {:noreply, landed} = MovementHandler.handle_step(first_timer, redirected)

      assert {landed.game_state.x, landed.game_state.y} == {51, 50}
      assert landed.game_state.walk_path == [{51, 51}, {51, 52}]
      assert {_due_at, 150, _timer} = landed.game_state.pending_step

      assert_received {:send, :gameplay,
                       {:self_move, %SelfMove{src_x: 51, src_y: 50, dst_x: 51, dst_y: 52}}}
    end

    test "a redirect unreachable from the landed cell stops the walk there" do
      {:noreply, walking} = MovementHandler.handle_request_move(idle_state(), 52, 50)
      {:noreply, redirected} = MovementHandler.handle_request_move(walking, 60, 60)

      {:noreply, landed} = MovementHandler.handle_step(step_timer(walking), redirected)

      assert {landed.game_state.x, landed.game_state.y} == {51, 50}
      assert landed.game_state.movement_state == :standing
      assert_received {:send, :gameplay, {:move_stop, %MoveStop{gid: 1, x: 51, y: 50}}}
    end
  end

  describe "handle_hit_stop/1" do
    setup do
      stub(Movement, :set_position, fn _type, _id, _state, _map -> :ok end)
      stub(SpatialIndex, :get_players_in_range, fn _, _, _, _ -> [] end)
      stub(SpatialIndex, :get_units_in_range, fn :mob, _, _, _, _ -> [] end)
      :ok
    end

    defp walking(step) do
      state = moving_state()
      game_state = PlayerState.set_path(state.game_state, [{51, 50}, {52, 50}])
      %{state | game_state: %{game_state | pending_step: step}}
    end

    test "with at most half the step left, finishes it and ends the walk there" do
      step = HitStop.schedule({:movement, :movement_tick}, 0)

      {:noreply, stopped} = MovementHandler.handle_hit_stop(walking(step))

      assert {stopped.game_state.x, stopped.game_state.y} == {51, 50}
      assert stopped.game_state.movement_state == :standing
      assert_received {:send, :gameplay, {:move_stop, %MoveStop{gid: 1, x: 51, y: 50}}}
    end

    test "with more than half the step left, stays on its cell and drops the step's timer" do
      step = HitStop.schedule({:movement, :movement_tick}, 150)

      {:noreply, stopped} = MovementHandler.handle_hit_stop(walking(step))

      assert {stopped.game_state.x, stopped.game_state.y} == {50, 50}
      assert stopped.game_state.movement_state == :standing
      assert_received {:send, :gameplay, {:move_stop, %MoveStop{gid: 1, x: 50, y: 50}}}
      refute_receive {:timeout, _timer, {:movement, :movement_tick}}, 200
    end

    test "a standing player is untouched" do
      state = %{game_state: PlayerState.new(character()), connection_pid: self()}

      assert {:noreply, ^state} = MovementHandler.handle_hit_stop(state)
    end
  end

  describe "handle_walk_delay/2" do
    setup do
      stub(Movement, :set_position, fn _type, _id, _state, _map -> :ok end)
      stub(SpatialIndex, :get_players_in_range, fn _, _, _, _ -> [] end)
      stub(SpatialIndex, :get_units_in_range, fn :mob, _, _, _, _ -> [] end)
      :ok
    end

    test "stops a walk as a hit does and holds the player until the delay ends" do
      before = HitStop.now()
      state = walking(HitStop.schedule({:movement, :movement_tick}, 150))

      {:noreply, delayed} = MovementHandler.handle_walk_delay(state, 300)

      assert {delayed.game_state.x, delayed.game_state.y} == {50, 50}
      assert delayed.game_state.movement_state == :standing
      assert delayed.game_state.walk_delay_until in (before + 300)..(HitStop.now() + 300)
      refute_receive {:combat, {:auto_attack, _target}}, 50
    end

    test "a delay already running past it is kept and stops nothing" do
      state = walking(HitStop.schedule({:movement, :movement_tick}, 150))
      until = HitStop.now() + 5_000
      state = put_in(state.game_state.walk_delay_until, until)

      {:noreply, kept} = MovementHandler.handle_walk_delay(state, 300)

      assert kept.game_state.movement_state == :moving
      assert kept.game_state.walk_delay_until == until
    end

    test "an attack chase resumes one millisecond after the delay" do
      state = walking(HitStop.schedule({:movement, :movement_tick}, 150))
      chasing = PlayerState.set_combat_intent(state.game_state, 2000, 7, {60, 60})
      {:ok, chasing} = PlayerState.transition_to(chasing, :combat_moving)

      {:noreply, _delayed} =
        MovementHandler.handle_walk_delay(%{state | game_state: chasing}, 100)

      refute_received {:combat, {:auto_attack, 2000}}
      assert_receive {:combat, {:auto_attack, 2000}}, 500
    end
  end

  describe "handle_movement_tick/1 status gating" do
    test "a moving player who becomes restricted stops and is snapped back" do
      stub(Interpreter, :can_move?, fn :player, 1 -> false end)

      {:noreply, new_state} = MovementHandler.handle_movement_tick(moving_state())

      assert new_state.game_state.movement_state == :standing
      assert new_state.game_state.walk_path == []
      assert_received {:send, :gameplay, {:move_stop, %MoveStop{gid: 1, x: 50, y: 50}}}
    end

    test "an unafflicted moving player is not stopped by the gate" do
      stub(Movement, :set_position, fn _type, _id, _state, _map -> :ok end)

      stub(SpatialIndex, :get_players_in_range, fn _, _, _, _ -> [] end)
      stub(SpatialIndex, :get_units_in_range, fn :mob, _, _, _, _ -> [] end)

      {:noreply, _new_state} = MovementHandler.handle_movement_tick(moving_state())

      refute_received {:send, :gameplay, {:move_stop, %MoveStop{}}}
    end

    test "a dynamic movement blocker stops the player before it steps into the cell" do
      stub(Cell, :traversable?, fn "prontera", x, y -> {x, y} != {51, 50} end)
      stub(Pathfinding, :rewalk_path, fn _map, _from, _destination -> {:error, :no_path} end)
      stub(Movement, :set_position, fn _type, _id, _state, _map -> :ok end)

      {:noreply, new_state} = MovementHandler.handle_movement_tick(moving_state())

      assert {new_state.game_state.x, new_state.game_state.y} == {50, 50}
      assert new_state.game_state.movement_state == :standing
      assert_received {:send, :gameplay, {:move_stop, %MoveStop{gid: 1, x: 50, y: 50}}}
    end
  end

  describe "handle_message/2 inbound dispatch" do
    test "a MoveRequest drives handle_request_move with the same destination" do
      {:noreply, new_state} =
        PacketHandler.handle_message(%MoveRequest{dest_x: 51, dest_y: 50}, idle_state())

      assert new_state.game_state.movement_state == :moving
      assert List.last(new_state.game_state.walk_path) == {51, 50}

      assert_received {:send, :gameplay,
                       {:self_move, %SelfMove{src_x: 50, src_y: 50, dst_x: 51, dst_y: 50}}}
    end
  end

  describe "handle_visibility_update/1 observer lifecycle" do
    test "a connected corpse keeps player and skill-unit observer visibility" do
      test_pid = self()

      corpse = %{
        idle_state().game_state
        | action_state: :dead,
          stats: %{current_state: %{hp: 0}},
          visible_players: MapSet.new(),
          visible_skill_units: MapSet.new()
      }

      group = %Group{
        group_id: 77,
        skill_id: 12,
        skill_name: :wz_icewall,
        level: 1,
        caster_id: 2,
        caster_type: :player,
        map_name: "prontera",
        center: {50, 50},
        cells: [{50, 50}]
      }

      stub(SpatialIndex, :get_players_in_range, fn _, _, _, _ -> [2] end)
      stub(SpatialIndex, :get_units_in_range, fn :mob, _, _, _, _ -> [] end)
      stub(SpatialIndex, :update_visibility, fn _, _, _ -> :ok end)

      stub(UnitRegistry, :get_player_pid, fn player_id when player_id in [1, 2] ->
        {:ok, self()}
      end)

      stub(SkillUnit, :in_range, fn _, _, _, _, _, _ -> [group] end)

      stub(SkillUnitManager, :sync_view, fn observer_id, enter_ids, leave_ids ->
        send(test_pid, {:sync_view, observer_id, enter_ids, leave_ids})
        MapSet.new(enter_ids -- leave_ids)
      end)

      updated = MovementHandler.handle_visibility_update(corpse)

      assert_receive {:"$gen_cast", {:visibility, {:player_entered_view, 2}}}
      assert_receive {:"$gen_cast", {:visibility, {:player_entered_view, 1}}}
      assert_received {:sync_view, 1, [77], []}
      assert updated.visible_players == MapSet.new([2])
      assert updated.visible_skill_units == MapSet.new([77])
    end
  end

  describe "handle_visibility_update/1 mob lifecycle" do
    test "a newly-visible mob yields a UnitSpawn; a now-hidden mob yields a UnitDespawn" do
      test_pid = self()
      game_state = %{idle_state().game_state | visible_mobs: MapSet.new([99])}

      stub(SpatialIndex, :get_players_in_range, fn _, _, _, _ -> [] end)
      stub(SpatialIndex, :get_units_in_range, fn :mob, _, _, _, _ -> [42] end)
      stub(SpatialIndex, :update_visibility, fn _, _, _ -> :ok end)

      mob_state =
        %MobState{
          instance_id: 42,
          mob_id: 1002,
          mob_data: mob_definition(),
          spawn_ref: nil,
          map_name: "prontera",
          x: 51,
          y: 50,
          dir: 0,
          hp: 50,
          sp: 0,
          spawned_at: System.system_time(:second),
          is_dead: false
        }
        |> Aesir.TestMob.publish(max_hp: 60, max_sp: 0, walk_speed: 200)

      # Both the mob spawn and the mob despawn target the same observing player
      # session. Forward every cast to the test process so we can assert both.
      observer_pid =
        spawn(fn -> forward_casts(test_pid) end)

      stub(UnitRegistry, :get_player_pid, fn 1 -> {:ok, observer_pid} end)

      stub(UnitRegistry, :get_unit, fn :mob, 42 ->
        {:ok, {MobSession, mob_state, observer_pid}}
      end)

      _ = MovementHandler.handle_visibility_update(game_state)

      assert_receive {:cast, %UnitSpawn{gid: 42, moving: false, name: "Poring"}}, 500
      assert_receive {:cast, %UnitDespawn{gid: 99, reason: 0}}, 500
    end

    test "a newly-visible mob's spawn carries its sprite-state aggregate" do
      test_pid = self()
      game_state = idle_state().game_state

      stub(StatusDisplay, :spawn_state, fn :mob, 42 ->
        %{body_state: 1, health_state: 4, effect_state: 0, virtue: 0}
      end)

      stub(SpatialIndex, :get_players_in_range, fn _, _, _, _ -> [] end)
      stub(SpatialIndex, :get_units_in_range, fn :mob, _, _, _, _ -> [42] end)
      stub(SpatialIndex, :update_visibility, fn _, _, _ -> :ok end)

      mob_state = mob_state(42)

      observer_pid = spawn(fn -> forward_casts(test_pid) end)
      stub(UnitRegistry, :get_player_pid, fn 1 -> {:ok, observer_pid} end)

      stub(UnitRegistry, :get_unit, fn :mob, 42 ->
        {:ok, {MobSession, mob_state, observer_pid}}
      end)

      _ = MovementHandler.handle_visibility_update(game_state)

      assert_receive {:cast,
                      %UnitSpawn{
                        gid: 42,
                        body_state: 1,
                        health_state: 4,
                        effect_state: 0,
                        virtue: 0
                      }},
                     500
    end

    test "a newly-visible mob follows its spawn with active icons to the observer" do
      test_pid = self()
      game_state = idle_state().game_state

      icon = %Aesir.Net.StatusChange{unit_id: 42, efst: 7, on: true}
      stub(StatusDisplay, :active_icons, fn :mob, 42 -> [icon] end)

      stub(Broadcast, :to_player, fn observer, packet ->
        send(test_pid, {:icon_to, observer, packet})
        :ok
      end)

      stub(SpatialIndex, :get_players_in_range, fn _, _, _, _ -> [] end)
      stub(SpatialIndex, :get_units_in_range, fn :mob, _, _, _, _ -> [42] end)
      stub(SpatialIndex, :update_visibility, fn _, _, _ -> :ok end)

      mob_state = mob_state(42)

      observer_pid = spawn(fn -> forward_casts(test_pid) end)
      stub(UnitRegistry, :get_player_pid, fn 1 -> {:ok, observer_pid} end)

      stub(UnitRegistry, :get_unit, fn :mob, 42 ->
        {:ok, {MobSession, mob_state, observer_pid}}
      end)

      _ = MovementHandler.handle_visibility_update(game_state)

      assert_receive {:icon_to, 1, ^icon}, 500
    end
  end

  describe "handle_visibility_update/1 warp lifecycle" do
    test "a newly-visible warp yields a UnitSpawn with object_type npc, sprite, x/y and name" do
      test_pid = self()
      game_state = %{idle_state().game_state | visible_warps: MapSet.new()}

      warp = %Warp{
        id: "prontera_izlude_gate",
        map: "prontera",
        to_map: "izlude",
        x: 60,
        y: 50,
        xs: 1,
        ys: 1,
        to_x: 150,
        to_y: 190,
        sprite: 45,
        name: "Izlude"
      }

      stub(Warps, :for_map, fn "prontera" -> {:ok, [warp]} end)
      stub(SpatialIndex, :get_players_in_range, fn _, _, _, _ -> [] end)
      stub(SpatialIndex, :get_units_in_range, fn :mob, _, _, _, _ -> [] end)
      stub(SpatialIndex, :update_visibility, fn _, _, _ -> :ok end)

      observer_pid = spawn(fn -> forward_casts(test_pid) end)
      stub(UnitRegistry, :get_player_pid, fn 1 -> {:ok, observer_pid} end)

      updated = MovementHandler.handle_visibility_update(game_state)

      assert_receive {:cast, %UnitSpawn{object_type: 0x1, job: 45, x: 60, y: 50, name: "Izlude"}},
                     500

      assert MapSet.member?(updated.visible_warps, Warp.Registry.entity_id(warp))
    end

    test "a warp on the corner of the view square becomes visible" do
      game_state = %{idle_state().game_state | visible_warps: MapSet.new()}
      {x, y} = {game_state.x + game_state.view_range, game_state.y + game_state.view_range}

      warp = %Warp{id: "corner", map: "prontera", to_map: "izlude", x: x, y: y, to_x: 0, to_y: 0}

      stub(Warps, :for_map, fn "prontera" -> {:ok, [warp]} end)
      stub(SpatialIndex, :get_players_in_range, fn _, _, _, _ -> [] end)
      stub(SpatialIndex, :get_units_in_range, fn :mob, _, _, _, _ -> [] end)
      stub(SpatialIndex, :update_visibility, fn _, _, _ -> :ok end)
      stub(UnitRegistry, :get_player_pid, fn 1 -> {:ok, self()} end)

      updated = MovementHandler.handle_visibility_update(game_state)

      assert MapSet.member?(updated.visible_warps, Warp.Registry.entity_id(warp))
    end

    test "a now-hidden warp yields a UnitDespawn with reason out_of_sight" do
      test_pid = self()

      warp = %Warp{
        id: "prontera_izlude_gate",
        map: "prontera",
        to_map: "izlude",
        x: 60,
        y: 50,
        xs: 1,
        ys: 1,
        to_x: 150,
        to_y: 190,
        sprite: 45,
        name: "Izlude"
      }

      game_state = %{
        idle_state().game_state
        | visible_warps: MapSet.new([Warp.Registry.entity_id(warp)])
      }

      # Warp is now out of view range (player at 50,50; warp at 200,200 -> dist 300).
      far_warp = %{warp | x: 200, y: 200}
      stub(Warps, :for_map, fn "prontera" -> {:ok, [far_warp]} end)
      stub(SpatialIndex, :get_players_in_range, fn _, _, _, _ -> [] end)
      stub(SpatialIndex, :get_units_in_range, fn :mob, _, _, _, _ -> [] end)
      stub(SpatialIndex, :update_visibility, fn _, _, _ -> :ok end)

      observer_pid = spawn(fn -> forward_casts(test_pid) end)
      stub(UnitRegistry, :get_player_pid, fn 1 -> {:ok, observer_pid} end)

      updated = MovementHandler.handle_visibility_update(game_state)

      assert_receive {:cast, %UnitDespawn{gid: gid, reason: 0}}, 500
      assert gid == Warp.Registry.entity_id(warp)
      assert MapSet.size(updated.visible_warps) == 0
    end

    test "a warp staying in view across a tick does not get a duplicate spawn packet" do
      test_pid = self()
      warp = %Warp{id: "w", map: "prontera", to_map: "izlude", x: 60, y: 50, to_x: 0, to_y: 0}

      game_state = %{
        idle_state().game_state
        | visible_warps: MapSet.new([Warp.Registry.entity_id(warp)])
      }

      stub(Warps, :for_map, fn "prontera" -> {:ok, [warp]} end)
      stub(SpatialIndex, :get_players_in_range, fn _, _, _, _ -> [] end)
      stub(SpatialIndex, :get_units_in_range, fn :mob, _, _, _, _ -> [] end)
      stub(SpatialIndex, :update_visibility, fn _, _, _ -> :ok end)

      observer_pid = spawn(fn -> forward_casts(test_pid) end)
      stub(UnitRegistry, :get_player_pid, fn 1 -> {:ok, observer_pid} end)

      warp_gid = Warp.Registry.entity_id(warp)

      _updated = MovementHandler.handle_visibility_update(game_state)

      refute_received {:cast, %UnitSpawn{gid: ^warp_gid}}
      refute_received {:cast, %UnitDespawn{gid: ^warp_gid}}
    end

    test "two warps on the same map get distinct, stable gids that never collide" do
      test_pid = self()

      warp_a = %Warp{id: "a", map: "prontera", to_map: "izlude", x: 60, y: 50, to_x: 0, to_y: 0}
      warp_b = %Warp{id: "b", map: "prontera", to_map: "geffen", x: 55, y: 45, to_x: 0, to_y: 0}

      game_state = %{idle_state().game_state | visible_warps: MapSet.new()}

      stub(Warps, :for_map, fn "prontera" -> {:ok, [warp_a, warp_b]} end)
      stub(SpatialIndex, :get_players_in_range, fn _, _, _, _ -> [] end)
      stub(SpatialIndex, :get_units_in_range, fn :mob, _, _, _, _ -> [] end)
      stub(SpatialIndex, :update_visibility, fn _, _, _ -> :ok end)

      observer_pid = spawn(fn -> forward_casts(test_pid) end)
      stub(UnitRegistry, :get_player_pid, fn 1 -> {:ok, observer_pid} end)

      id_a = Warp.Registry.entity_id(warp_a)
      id_b = Warp.Registry.entity_id(warp_b)
      assert id_a != id_b

      _updated = MovementHandler.handle_visibility_update(game_state)

      gids =
        Enum.flat_map(1..2, fn _ ->
          receive do
            {:cast, %UnitSpawn{gid: gid}} -> [gid]
          after
            500 -> []
          end
        end)

      assert Enum.sort(gids) == Enum.sort([id_a, id_b])
    end
  end

  describe "handle_visibility_update/1 skill-unit lifecycle" do
    test "syncs all skill-unit visibility changes with one manager call" do
      test_pid = self()

      groups = [
        %Group{
          group_id: 77,
          skill_id: 12,
          skill_name: :wz_icewall,
          level: 1,
          caster_id: 2,
          caster_type: :player,
          map_name: "prontera",
          center: {50, 50},
          cells: [{50, 50}, {51, 50}, {52, 50}]
        },
        %Group{
          group_id: 78,
          skill_id: 12,
          skill_name: :wz_icewall,
          level: 1,
          caster_id: 2,
          caster_type: :player,
          map_name: "prontera",
          center: {50, 50},
          cells: [{50, 50}]
        }
      ]

      stub(SpatialIndex, :get_players_in_range, fn _, _, _, _ -> [] end)
      stub(SpatialIndex, :get_units_in_range, fn :mob, _, _, _, _ -> [] end)
      stub(SpatialIndex, :update_visibility, fn _, _, _ -> :ok end)

      stub(SkillUnit, :in_range, fn _map, x, _y, _range, _observer_id, _party_id ->
        if x == 50, do: groups, else: []
      end)

      stub(SkillUnitManager, :sync_view, fn observer_id, enter_ids, leave_ids ->
        send(test_pid, {:sync_view, observer_id, enter_ids, leave_ids})
        MapSet.new(enter_ids -- leave_ids)
      end)

      entered = MovementHandler.handle_visibility_update(idle_state().game_state)
      assert_received {:sync_view, 1, [77, 78], []}
      assert entered.visible_skill_units == MapSet.new([77, 78])

      _still_visible = MovementHandler.handle_visibility_update(entered)
      refute_received {:sync_view, _, _, _}

      hidden =
        entered
        |> PlayerState.update_position(200, 50)
        |> MovementHandler.handle_visibility_update()

      assert_received {:sync_view, 1, [], [77, 78]}
      assert hidden.visible_skill_units == MapSet.new()

      reentered =
        hidden
        |> PlayerState.update_position(50, 50)
        |> MovementHandler.handle_visibility_update()

      assert_received {:sync_view, 1, [77, 78], []}
      assert reentered.visible_skill_units == MapSet.new([77, 78])
    end

    test "does not call the manager when the range diff is empty" do
      test_pid = self()

      stub(SkillUnitManager, :sync_view, fn _observer_id, _enter_ids, _leave_ids ->
        send(test_pid, :synced)
      end)

      updated = MovementHandler.handle_visibility_update(idle_state().game_state)

      assert updated.visible_skill_units == MapSet.new()
      refute_received :synced
    end

    test "keeps only manager-accepted groups when an entered group has expired" do
      group = %Group{
        group_id: 77,
        skill_id: 12,
        skill_name: :wz_icewall,
        level: 1,
        caster_id: 2,
        caster_type: :player,
        map_name: "prontera",
        center: {50, 50},
        cells: [{50, 50}]
      }

      stub(SpatialIndex, :get_players_in_range, fn _, _, _, _ -> [] end)
      stub(SpatialIndex, :get_units_in_range, fn :mob, _, _, _, _ -> [] end)
      stub(SpatialIndex, :update_visibility, fn _, _, _ -> :ok end)
      stub(SkillUnit, :in_range, fn _, _, _, _, _, _ -> [group] end)
      stub(SkillUnitManager, :sync_view, fn _observer_id, [77], [] -> MapSet.new() end)

      updated = MovementHandler.handle_visibility_update(idle_state().game_state)

      assert updated.visible_skill_units == MapSet.new()
    end
  end

  describe "handle_force_stop/1" do
    setup {Aesir.TestEtsSetup, :setup_ets_tables}

    test "halts a walking player and fixes its position" do
      {:noreply, stopped} = MovementHandler.handle_force_stop(session(moving_state()))

      assert {stopped.game_state.movement_state, stopped.game_state.walk_path} == {:standing, []}
      assert_received {:send, :gameplay, {:move_stop, %MoveStop{gid: 1, x: 50, y: 50}}}
    end

    test "fixes a standing player's position too" do
      {:noreply, stopped} = MovementHandler.handle_force_stop(session(idle_state()))

      assert stopped.game_state.movement_state == :standing
      assert_received {:send, :gameplay, {:move_stop, %MoveStop{gid: 1, x: 50, y: 50}}}
    end

    test "observers' next snapshot shows the stopped player standing" do
      %{game_state: walking} = moving_state()
      UnitRegistry.register_unit(:player, 1, PlayerState, walking, self())
      Movement.mark_dirty("prontera", :player, 1, 1)

      MovementHandler.handle_force_stop(session(%{game_state: walking}))

      assert Movement.drain_dirty("prontera") == [{:player, 1, 0}]
      assert [%SnapshotEntity{move_state: 0}] = SnapshotBuilder.entities_for([{:player, 1}])
    end

    defp session(%{game_state: game_state}),
      do: Factory.build(:session_state, game_state: game_state)
  end

  describe "handle_force_stop_movement/1" do
    setup {Aesir.TestEtsSetup, :setup_ets_tables}

    test "observers' next snapshot shows the stopped player standing" do
      %{game_state: walking} = moving_state()
      UnitRegistry.register_unit(:player, 1, PlayerState, walking, self())
      Movement.mark_dirty("prontera", :player, 1, 1)

      MovementHandler.handle_force_stop_movement(session(%{game_state: walking}))

      assert Movement.drain_dirty("prontera") == [{:player, 1, 0}]
      assert [%SnapshotEntity{move_state: 0}] = SnapshotBuilder.entities_for([{:player, 1}])
      assert_received {:send, :gameplay, {:move_stop, %MoveStop{gid: 1, x: 50, y: 50}}}
    end
  end

  defp idle_state do
    %{game_state: %{PlayerState.new(character()) | pending_map_load: nil}, connection_pid: self()}
  end

  defp attacking_state do
    ref = Process.send_after(self(), {:auto_attack, 2000}, 60_000)

    game_state =
      character()
      |> PlayerState.new()
      |> PlayerState.set_combat_intent(2000, 7, {60, 60})

    {:ok, attacking} = PlayerState.transition_to(game_state, :attacking)
    %{game_state: PlayerState.set_continuous_timer(attacking, ref), connection_pid: self()}
  end

  defp moving_state do
    game_state = PlayerState.set_path(PlayerState.new(character()), [{51, 50}])
    %{game_state: game_state, connection_pid: self()}
  end

  defp mob_state(instance_id) do
    %MobState{
      instance_id: instance_id,
      mob_id: 1002,
      mob_data: mob_definition(),
      spawn_ref: nil,
      map_name: "prontera",
      x: 51,
      y: 50,
      dir: 0,
      hp: 50,
      sp: 0,
      spawned_at: System.system_time(:second),
      is_dead: false
    }
    |> Aesir.TestMob.publish(max_hp: 60, max_sp: 0, walk_speed: 200)
  end

  defp mob_definition do
    %MobDefinition{
      id: 1002,
      aegis_name: "PORING",
      name: "Poring",
      level: 3,
      hp: 60,
      sp: 0,
      atk: 7,
      matk: 0,
      def: 0,
      mdef: 5,
      stats: %{str: 1, agi: 1, vit: 1, int: 0, dex: 6, luk: 30},
      attack_range: 1,
      skill_range: 10,
      chase_range: 12,
      element: {:water, 1},
      race: :plant,
      size: :medium,
      walk_speed: 200,
      attack_delay: 1_000,
      attack_motion: 672,
      client_attack_motion: 500,
      damage_motion: 480,
      ai_type: 0,
      class: Aesir.ZoneServer.Mmo.MobManagement.MobMode.class([]),
      modes: [],
      drops: []
    }
  end

  defp forward_casts(test_pid) do
    receive do
      {:"$gen_cast", {:send_packet, packet}} ->
        send(test_pid, {:cast, packet})
        forward_casts(test_pid)
    after
      1_000 -> :ok
    end
  end

  defp casting_state do
    game_state = PlayerState.new(character())
    token = make_ref()
    now = System.monotonic_time(:millisecond)
    timer_ref = Process.send_after(self(), {:cast_complete, token}, 60_000)

    context = %{
      skill_id: 14,
      skill_level: 10,
      target: :self,
      element: :water,
      started_at: now,
      fixed_until: now + 60_000,
      total_until: now + 60_000,
      timer_ref: timer_ref,
      token: token,
      interruptible: true
    }

    {:ok, casting} = PlayerState.transition_to(game_state, :casting, context)

    %{game_state: casting, connection_pid: self()}
  end

  defp character do
    %Character{
      id: 1,
      account_id: 100,
      name: "Mover",
      last_map: "prontera",
      last_x: 50,
      last_y: 50,
      sex: "M",
      hair: 1,
      hair_color: 0,
      clothes_color: 0,
      head_mid: 0,
      head_bottom: 0,
      robe: 0,
      str: 1,
      agi: 1,
      vit: 1,
      int: 1,
      dex: 1,
      luk: 1,
      base_level: 1,
      job_level: 1,
      class: 0
    }
  end
end
