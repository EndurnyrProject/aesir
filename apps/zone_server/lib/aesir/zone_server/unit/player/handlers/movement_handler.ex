defmodule Aesir.ZoneServer.Unit.Player.Handlers.MovementHandler do
  @moduledoc """
  Handles player movement operations including pathfinding, movement ticks, and broadcasting.
  Extracted from PlayerSession to improve modularity and maintainability.
  """

  require Logger

  alias Aesir.Commons.Metrics
  alias Aesir.Net.ItemOnGround
  alias Aesir.Net.ItemVanished
  alias Aesir.Net.Knockback
  alias Aesir.Net.MoveStop
  alias Aesir.Net.SelfMove
  alias Aesir.Net.UnitDespawn
  alias Aesir.Net.UnitSpawn
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Constants.DespawnReason
  alias Aesir.ZoneServer.Constants.ObjectType
  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Mmo.Combat.Knockback, as: CombatKnockback
  alias Aesir.ZoneServer.Mmo.ItemDrop.GroundItem
  alias Aesir.ZoneServer.Mmo.ItemDrop.GroundItemStore
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Caster.Player, as: PlayerCaster
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonRunning, as: Running
  alias Aesir.ZoneServer.Mmo.Skill.Unit, as: SkillUnit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager, as: SkillUnitManager
  alias Aesir.ZoneServer.Mmo.Skills.Sage.SaFreecast
  alias Aesir.ZoneServer.Mmo.Skills.Taekwon.TkRun
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Basilica
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.StatusDisplay
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.WaitingRoom
  alias Aesir.ZoneServer.Mmo.Woe.Rules
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Npc.MoveTarget
  alias Aesir.ZoneServer.Npc.Packets, as: NpcPackets
  alias Aesir.ZoneServer.Npc.Placement
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Npc.Relocation
  alias Aesir.ZoneServer.Npc.Session, as: NpcSession
  alias Aesir.ZoneServer.Npc.Shop
  alias Aesir.ZoneServer.Npc.Shops
  alias Aesir.ZoneServer.Npc.Tomb
  alias Aesir.ZoneServer.Npc.Warp
  alias Aesir.ZoneServer.Npc.Warps
  alias Aesir.ZoneServer.Pathfinding
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Concealment
  alias Aesir.ZoneServer.Unit.ConfusedWalk
  alias Aesir.ZoneServer.Unit.HitStop
  alias Aesir.ZoneServer.Unit.Homunculus.SpawnView, as: HomunculusSpawnView
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Movement
  alias Aesir.ZoneServer.Unit.MovementEngine
  alias Aesir.ZoneServer.Unit.Pet.Handlers.MovementHandler, as: PetMovementHandler
  alias Aesir.ZoneServer.Unit.Pet.SpawnView, as: PetSpawnView
  alias Aesir.ZoneServer.Unit.Player.ActionBlocks
  alias Aesir.ZoneServer.Unit.Player.Handlers.NavigationHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.NpcInteractionHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatusManager
  alias Aesir.ZoneServer.Unit.Player.Handlers.TouchHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.WaitingRoomHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.WarpHandler
  alias Aesir.ZoneServer.Unit.Player.Handoff
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.SessionTimers
  alias Aesir.ZoneServer.Unit.Player.StateCommit
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.StaticEntity
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @doc """
  Takes the walk step whose timer is `timer`, or drops it when it is not the
  player's recorded pending step: the walk it belonged to was stopped.
  """
  @spec handle_step(reference(), SessionState.t()) :: {:noreply, SessionState.t()}
  def handle_step(timer, %{game_state: game_state} = state) do
    if HitStop.current?(game_state.pending_step, timer),
      do: handle_movement_tick(state),
      else: {:noreply, state}
  end

  @doc """
  Handles movement tick processing for a walking player.

  ## Parameters
    - state: The player session state

  ## Returns
    - {:noreply, updated_state} - Updated state with new position/walking status
  """
  def handle_movement_tick(state)

  def handle_movement_tick(%{game_state: %{movement_state: :standing}} = state) do
    {:noreply, state}
  end

  def handle_movement_tick(%{game_state: %{movement_state: :moving, walk_path: []}} = state) do
    game_state = PlayerState.stop_walking(state.game_state)
    updated_state = %{state | game_state: game_state}

    # Send message to self for movement completion handling
    # This allows PlayerSession to orchestrate based on state
    send(self(), {:movement, :movement_completed})

    {:noreply, updated_state}
  end

  def handle_movement_tick(%{game_state: game_state} = state)
      when game_state.movement_state == :moving do
    if run_current?(game_state) and Interpreter.can_move?(:player, game_state.character_id) and
         not step_delayed?(game_state) do
      step_walk_path(state, game_state)
    else
      stop_restricted_walk(state, game_state)
    end
  end

  # A run walk goes on only while the Running that drives it is held: one that
  # ended elsewhere stops the walk where it stands.
  defp run_current?(%PlayerState{running: nil}), do: true

  defp run_current?(%PlayerState{running: generation, character_id: id}),
    do: match?(%StatusEntry{generation: ^generation}, current_run(id))

  # A walk delay never stops a run walk: the run goes on through it.
  defp step_delayed?(%PlayerState{running: nil} = game_state),
    do: PlayerState.walk_delayed?(game_state, System.monotonic_time(:millisecond))

  defp step_delayed?(_running), do: false

  defp step_walk_path(state, game_state) do
    case game_state.walk_path do
      [{next_x, next_y} | _] = walk_path ->
        if segment_traversable?(
             game_state.map_name,
             {game_state.x, game_state.y},
             {next_x, next_y}
           ) do
          step_player(state, game_state, {next_x, next_y}, tl(walk_path))
        else
          handle_blocked_player(
            state,
            %{game_state | walk_target: nil},
            game_state.walk_target || List.last(walk_path)
          )
        end
    end
  end

  @doc """
  How long, in milliseconds, this player's step from `from` to `to` takes.

  The delay is `MovementEngine.step_delay/3` of the player's current walk
  speed (`StatusManager.current_walk_speed/1`), which while a cast is in flight
  with Free Cast learned is the speed under Free Cast's rate. Each step reads
  it, so the remaining cells retime themselves when the cast starts or ends.
  """
  @spec step_delay(PlayerState.t(), {integer(), integer()}, {integer(), integer()}) ::
          non_neg_integer()
  def step_delay(game_state, from, to) do
    game_state
    |> StatusManager.current_walk_speed()
    |> MovementEngine.step_delay(from, to)
  end

  defp stop_restricted_walk(state, game_state) do
    {game_state, events} = end_run(game_state)
    stopped = %{state | game_state: PlayerState.stop_walking(game_state)}
    publish_stop(stopped)
    {:noreply, StatusManager.refresh_events(stopped, events)}
  end

  defp publish_stop(%{game_state: game_state} = state) do
    packet = %MoveStop{gid: game_state.character_id, x: game_state.x, y: game_state.y}
    MessageRouter.send_to(state.connection_pid, packet)
    broadcast_stop_to_nearby(game_state, packet)
  end

  defp step_player(state, game_state, {next_x, next_y}, remaining_path) do
    # Facing toward the cell we are stepping into.
    dir = Geometry.calculate_direction(game_state.x, game_state.y, next_x, next_y)

    # Update game state with new position
    updated_game_state =
      game_state
      |> PlayerState.update_position(next_x, next_y)
      |> PlayerState.update_direction(dir)
      |> Map.put(:walk_path, remaining_path)

    # Route through the single choke point so the spatial index + registry
    # are synced and the unit is marked dirty for the per-map broadcaster.
    Movement.set_position(
      :player,
      updated_game_state.character_id,
      updated_game_state,
      updated_game_state.map_name
    )

    Basilica.sync_cell_status(updated_game_state)

    # Handle visibility updates
    updated_game_state = handle_visibility_update(updated_game_state)

    # Trigger areas the step left are dropped before the cell is checked, as
    # the reference does: a warp underfoot wins over every touch area.
    state = TouchHandler.leave_areas(%{state | game_state: updated_game_state})

    case maybe_trigger_warp(state.game_state) do
      {:warp_fired, marked_state, warp} ->
        {:noreply, fire_warp(%{state | game_state: marked_state}, warp, :queue)}

      :no_warp ->
        touched_state =
          state
          |> TouchHandler.scan()
          |> NavigationHandler.on_moved()
          |> SkillHandler.schedule_step_action(half_step(updated_game_state, {next_x, next_y}))

        continue_walk(touched_state, {next_x, next_y})
    end
  end

  # The walk goes on from the state the touch and navigation hooks left: a
  # hook that stopped it schedules nothing; the next tick is priced by the
  # step it will take, so entering each cell lines up with the client's
  # per-cell interpolation.
  defp continue_walk(%{game_state: game_state} = state, from) do
    cond do
      game_state.movement_state != :moving -> {:noreply, state}
      game_state.walk_target != nil -> redirect_walk(state)
      game_state.walk_path == [] -> finish_walk(state)
      true -> schedule_next_step(state, from)
    end
  end

  # A remembered skill use is tried half a step after the cell is entered: half
  # the next step's time, or half a straight step at the end of the walk.
  defp half_step(%{walk_path: [next | _]} = game_state, cell),
    do: div(step_delay(game_state, cell, next), 2)

  defp half_step(game_state, {x, y}), do: div(step_delay(game_state, {x, y}, {x + 1, y}), 2)

  defp schedule_next_step(%{game_state: game_state} = state, from) do
    interval = step_delay(game_state, from, hd(game_state.walk_path))
    {:noreply, %{state | game_state: schedule_step(game_state, interval)}}
  end

  # Path completed: stop and broadcast the standing transition so the client's
  # last snapshot sample flips move_state back to idle. A player still running
  # runs on from here instead.
  defp finish_walk(%{game_state: %{running: generation, character_id: id}} = state)
       when is_integer(generation) do
    case current_run(id) do
      %StatusEntry{generation: ^generation, val4: 1} = running -> {:noreply, run(state, running)}
      _ended -> finish_walk(%{state | game_state: %{state.game_state | running: nil}})
    end
  end

  defp finish_walk(state) do
    game_state = PlayerState.stop_walking(state.game_state)
    Movement.set_position(:player, game_state.character_id, game_state, game_state.map_name)
    send(self(), {:movement, :movement_completed})
    {:noreply, %{state | game_state: game_state}}
  end

  # A move request made while walking takes effect on the cell the step just
  # landed on: the new path starts there, and a target that cannot be reached
  # from it stops the walk.
  defp redirect_walk(%{game_state: game_state} = state) do
    {dest_x, dest_y} = destination = game_state.walk_target
    game_state = %{game_state | walk_target: nil}

    with {:ok, map_data} <- MapCache.get(game_state.map_name),
         {:ok, path} <-
           Pathfinding.rewalk_path(map_data, {game_state.x, game_state.y}, destination) do
      case path do
        [] ->
          finish_walk(%{state | game_state: game_state})

        _ ->
          {:noreply, %{state | game_state: start_walk(state, game_state, path, dest_x, dest_y)}}
      end
    else
      _ ->
        stopped = %{state | game_state: PlayerState.stop_walking(game_state)}

        Movement.set_position(
          :player,
          game_state.character_id,
          stopped.game_state,
          game_state.map_name
        )

        publish_stop(stopped)
        {:noreply, stopped}
    end
  end

  # Starts a walk along `path`: the client is told, and the first step lands
  # after its own cost, keeping the server position in lockstep with the
  # client's interpolation instead of one cell ahead.
  defp start_walk(state, game_state, path, dest_x, dest_y) do
    game_state = PlayerState.set_path(game_state, path)

    MessageRouter.send_to(state.connection_pid, %SelfMove{
      start_time: System.monotonic_time(:millisecond),
      src_x: game_state.x,
      src_y: game_state.y,
      dst_x: dest_x,
      dst_y: dest_y
    })

    schedule_step(game_state, step_delay(game_state, {game_state.x, game_state.y}, hd(path)))
  end

  @doc """
  When an NPC or warp is enabled, unhidden or uncloaked, checks only
  `appeared_gid`, even if the player's NPC clicks are blocked. When a
  concealing status ends, checks the whole cell instead: the warp underfoot
  first, then the NPC trigger areas if no warp fired. Blocked players skip
  the status-end check.
  Skipped while a warp or map load is pending, when the player has moved on
  since `{map, x, y}`, or when it is dead.
  """
  @spec recheck_touch(map(), {String.t(), integer(), integer()}, non_neg_integer() | nil) ::
          {:noreply, map()}
  def recheck_touch(state, position, appeared_gid \\ nil)

  def recheck_touch(
        %{game_state: %{map_name: map, x: x, y: y} = game_state} = state,
        {map, x, y},
        appeared_gid
      )
      when game_state.action_state != :dead and is_nil(game_state.pending_map_load) do
    if is_integer(appeared_gid),
      do: {:noreply, touch_appeared(state, appeared_gid)},
      else: {:noreply, retouch(state, &elem(&1, 1))}
  end

  def recheck_touch(state, _position, _appeared_gid), do: {:noreply, state}

  defp touch_appeared(%{game_state: game_state} = state, gid) do
    case game_state |> TouchHandler.appeared_warp(gid) |> trigger_warp(game_state) do
      {:warp_fired, marked_state, warp} ->
        fire_warp(%{state | game_state: marked_state}, warp, :queue)

      :no_warp ->
        TouchHandler.touch_appeared(state, gid)
    end
  end

  @typedoc """
  What runs once a touch check is over: `{:warped, state}` when the check
  fired a warp or the script it started warped the player, `{:stale, state}`
  when the player died or moved while that script ran, else
  `{:landed, state}`.
  """
  @type continuation :: ({:landed | :warped | :stale, SessionState.t()} -> SessionState.t())

  @doc """
  The touch check of the cell the player stands on: the warp underfoot fires,
  or else the NPC trigger areas are touched. No area is left and no pet is
  checked, as when an OnTouch status ends. A warp fired here is queued on the
  session, or with `warp: :now` relocates the player before `continue` runs.
  `continue` runs at once unless the touch started a script. That script runs
  in its own process, so `continue` then waits until it first waits for the
  player, detaches them or ends (`NpcInteractionHandler.after_script/3`, as
  `owner`, default `:touch`), and
  gets `:stale` if the player died (even if revived) or moved by other means
  meanwhile, `:warped` if only a warp advanced the epoch.
  """
  @spec retouch(SessionState.t(), continuation(), [
          {:warp, :queue | :now} | {:owner, NpcInteractionHandler.owner()}
        ]) :: SessionState.t()
  def retouch(%{game_state: game_state} = state, continue, opts \\ []) do
    case maybe_trigger_warp(game_state) do
      {:warp_fired, marked_state, warp} ->
        warped = fire_warp(%{state | game_state: marked_state}, warp, opts[:warp] || :queue)
        continue.({:warped, warped})

      :no_warp ->
        scanned = TouchHandler.scan(state)

        if scanned.interaction_lock == state.interaction_lock do
          continue.({:landed, scanned})
        else
          token = landing_token(scanned.game_state)

          NpcInteractionHandler.after_script(
            scanned,
            &continue_if_still(&1, token, continue),
            opts[:owner] || :touch
          )
        end
    end
  end

  defp landing_token(game_state), do: {game_state.deferred_epoch, game_state.move_count}

  defp continue_if_still(%{game_state: game_state} = state, {epoch, moves}, continue) do
    cond do
      game_state.last_death_epoch > epoch or not Unit.living?(game_state) or
          game_state.move_count != moves ->
        continue.({:stale, state})

      game_state.deferred_epoch != epoch ->
        continue.({:warped, state})

      true ->
        continue.({:landed, state})
    end
  end

  # Fires when the player's cell sits inside a warp's area: cancel the
  # remaining walk and mark the warp for `fire_warp/3`. The per-player
  # re-trigger cooldown guards the same-map-destination instant re-fire loop;
  # within the cooldown this is a no-op and the walk continues.
  @spec maybe_trigger_warp(PlayerState.t()) :: {:warp_fired, PlayerState.t(), Warp.t()} | :no_warp
  defp maybe_trigger_warp(game_state),
    do: game_state |> TouchHandler.warp_underfoot() |> trigger_warp(game_state)

  defp trigger_warp(nil, _game_state), do: :no_warp

  defp trigger_warp(%Warp{} = warp, game_state) do
    if PlayerState.within_warp_cooldown?(game_state) do
      :no_warp
    else
      marked =
        game_state
        |> PlayerState.mark_warp()
        |> PlayerState.stop_walking()

      Movement.set_position(:player, marked.character_id, marked, marked.map_name)

      {:warp_fired, marked, warp}
    end
  end

  defp fire_warp(state, %Warp{} = warp, :queue) do
    PlayerSession.warp(self(), warp.to_map, warp.to_x, warp.to_y)
    state
  end

  defp fire_warp(state, %Warp{} = warp, :now) do
    {:noreply, warped} = WarpHandler.handle_warp(warp.to_map, warp.to_x, warp.to_y, state)
    warped
  end

  # A run walk whose next cell closed stops there and the player stays running:
  # a run takes no other path, and only a forced stop or Running's own end ends
  # it from there.
  defp handle_blocked_player(state, %PlayerState{running: generation} = game_state, _dest)
       when is_integer(generation) do
    game_state = PlayerState.stop_walking(game_state)
    Movement.set_position(:player, game_state.character_id, game_state, game_state.map_name)
    packet = %MoveStop{gid: game_state.character_id, x: game_state.x, y: game_state.y}
    MessageRouter.send_to(state.connection_pid, packet)
    {:noreply, %{state | game_state: game_state}}
  end

  defp handle_blocked_player(state, game_state, {dest_x, dest_y} = destination) do
    with {:ok, map_data} <- MapCache.get(game_state.map_name),
         {:ok, [_ | _] = path} <-
           Pathfinding.rewalk_path(map_data, {game_state.x, game_state.y}, destination) do
      {:noreply, %{state | game_state: start_walk(state, game_state, path, dest_x, dest_y)}}
    else
      _ ->
        game_state = PlayerState.stop_walking(game_state)

        Movement.set_position(:player, game_state.character_id, game_state, game_state.map_name)

        packet = %MoveStop{gid: game_state.character_id, x: game_state.x, y: game_state.y}
        MessageRouter.send_to(state.connection_pid, packet)

        {:noreply, %{state | game_state: game_state}}
    end
  end

  defp schedule_step(game_state, delay),
    do: %{game_state | pending_step: HitStop.schedule({:movement, :movement_tick}, delay)}

  # A step re-checks only the cells it enters: the path already decided the
  # corners it may cut.
  defp segment_traversable?(_map_name, {x, y}, {x, y}), do: true

  defp segment_traversable?(map_name, {x, y}, {next_x, next_y}) do
    steps = max(abs(next_x - x), abs(next_y - y))
    dx = sign(next_x - x)
    dy = sign(next_y - y)

    Enum.all?(1..steps, fn step -> Cell.traversable?(map_name, x + dx * step, y + dy * step) end)
  end

  defp sign(n) when n > 0, do: 1
  defp sign(n) when n < 0, do: -1
  defp sign(_), do: 0

  @doc """
  Handles a movement request from the client.

  ## Parameters
    - state: The player session state
    - dest_x: Destination X coordinate
    - dest_y: Destination Y coordinate

  ## Returns
    - {:noreply, updated_state} - Updated state with movement path or error handling
  """
  @spec handle_request_move(SessionState.t(), integer(), integer(), keyword()) ::
          {:noreply, SessionState.t()}
  def handle_request_move(state, dest_x, dest_y, opts \\ [])

  # A running player walks only where its run takes it. A run walk whose
  # Running ended elsewhere stops first.
  def handle_request_move(%{game_state: game_state} = state, dest_x, dest_y, opts) do
    if Running.active?(game_state),
      do: {:noreply, state},
      else: state |> stop_ended_run() |> move_unless_blocked(dest_x, dest_y, opts)
  end

  # A blocked walk is refused without a reply; a walk under way goes on.
  defp move_unless_blocked(%{game_state: game_state} = state, dest_x, dest_y, opts) do
    if ActionBlocks.blocked?(game_state, :move) or not cast_allows_walk?(game_state),
      do: {:noreply, state},
      else: request_move(state, dest_x, dest_y, opts)
  end

  defp stop_ended_run(%{game_state: %PlayerState{running: nil}} = state), do: state

  defp stop_ended_run(%{game_state: %PlayerState{movement_state: :moving} = game_state} = state) do
    {:noreply, stopped} = stop_restricted_walk(state, game_state)
    stopped
  end

  defp stop_ended_run(%{game_state: game_state} = state),
    do: StateCommit.commit(state, %{game_state | running: nil})

  @exceed_break 2316
  @guild_skills 10_000..10_019

  defp cast_allows_walk?(%{casting: nil}), do: true
  defp cast_allows_walk?(%{casting: %{skill_id: @exceed_break}}), do: true
  defp cast_allows_walk?(%{casting: %{skill_id: id}}) when id in @guild_skills, do: false
  defp cast_allows_walk?(game_state), do: SaFreecast.known?(game_state)

  defp request_move(
         %{game_state: game_state} = state,
         dest_x,
         dest_y,
         opts
       ) do
    if Interpreter.can_move?(:player, game_state.character_id) and
         not PlayerState.walk_delayed?(game_state, SessionState.input_time(state)) do
      do_request_move(state, game_state, dest_x, dest_y, opts)
    else
      delay_or_refuse_move(state, dest_x, dest_y, opts)
    end
  end

  # A walk the player's own action starts (toward a target, a skill's range or
  # an item) stands in for the client's walk request, so it waits for a walk
  # delay as one does. Any other refused walk gives its action up.
  defp delay_or_refuse_move(
         %{game_state: game_state, connection_pid: connection_pid} = state,
         dest_x,
         dest_y,
         opts
       ) do
    if opts != [] and delayed_walk?(game_state, SessionState.input_time(state)) do
      retry_walk(state, {:delayed_walk, dest_x, dest_y, opts, walk_action(game_state)})
      {:noreply, StateCommit.commit(state, game_state)}
    else
      packet = %MoveStop{gid: game_state.character_id, x: game_state.x, y: game_state.y}
      MessageRouter.send_to(connection_pid, packet)

      if opts == [],
        do: {:noreply, state},
        else:
          {:noreply, StateCommit.commit(state, maybe_clear_action_intent(game_state, [], :idle))}
    end
  end

  @walk_delay_retry_window 2000

  @doc """
  Handles the client's walk request: a running player's, or one with no path to
  its destination, does nothing. Any other request ends the player's attack,
  even when the walk is then delayed or refused. A request while the walk delay
  has less than 2 s left is re-issued one millisecond after the delay ends
  (`{:movement, {:delayed_walk, x, y}}`, `handle_delayed_walk/3`); otherwise it
  is `handle_request_move/3`. The delay left is read at the request's arrival
  (`SessionState.input_time/1`).
  """
  @spec handle_walk_request(map(), integer(), integer()) :: {:noreply, map()}
  def handle_walk_request(%{game_state: game_state} = state, dest_x, dest_y) do
    if Running.active?(game_state) or not reachable?(game_state, {dest_x, dest_y}) do
      {:noreply, state}
    else
      {:noreply, state} = walk_or_retry(state, dest_x, dest_y)
      {:noreply, end_attack_for_walk(state)}
    end
  end

  # A walk that set out from an attack already dropped it; a target still held
  # (a delayed or refused walk, a target kept outside an attack) is dropped here.
  defp end_attack_for_walk(%{game_state: game_state} = state) do
    if attacking?(game_state),
      do: StateCommit.commit(state, end_attack(game_state)),
      else: state
  end

  defp attacking?(%PlayerState{action_state: action, combat_target_id: target_id}),
    do: action in [:attacking, :combat_moving] or target_id != nil

  defp reachable?(game_state, destination) do
    case MapCache.get(game_state.map_name) do
      {:ok, map_data} ->
        match?(
          {:ok, _path},
          Pathfinding.walk_path(map_data, {game_state.x, game_state.y}, destination)
        )

      {:error, :not_found} ->
        false
    end
  end

  # A chase walk under way goes on as a plain walk.
  defp end_attack(%PlayerState{action_state: action} = game_state)
       when action in [:attacking, :combat_moving] do
    next = if game_state.movement_state == :moving, do: :moving, else: :idle
    clear_intent(game_state, &PlayerState.clear_combat_intent/1, next)
  end

  defp end_attack(game_state), do: PlayerState.stop_attack(game_state)

  defp walk_or_retry(%{game_state: game_state} = state, dest_x, dest_y) do
    if delayed_walk?(game_state, SessionState.input_time(state)) do
      retry_walk(state, {:delayed_walk, dest_x, dest_y})
      {:noreply, state}
    else
      handle_request_move(state, dest_x, dest_y)
    end
  end

  # Only a walk delay with less than 2 s left holds the player back.
  defp delayed_walk?(game_state, arrived_at) do
    Interpreter.can_move?(:player, game_state.character_id) and
      PlayerState.walk_delayed?(game_state, arrived_at) and
      game_state.walk_delay_until - arrived_at < @walk_delay_retry_window
  end

  defp retry_walk(%{game_state: game_state}, event) do
    retry_in = game_state.walk_delay_until + 1 - System.monotonic_time(:millisecond)
    SessionTimers.send_after({:movement, event}, max(retry_in, 0))
  end

  # What a walking action heads for; any newer action changes it.
  defp walk_action(game_state) do
    Map.take(game_state, [:action_state, :state_context, :combat_target_id, :pickup_target_id])
  end

  @doc """
  Walks a delayed walk toward an action's target: it starts if the player may
  move now and is still at that action, else nothing happens.
  """
  @spec handle_delayed_walk(SessionState.t(), integer(), integer(), keyword(), map()) ::
          {:noreply, SessionState.t()}
  def handle_delayed_walk(%{game_state: game_state} = state, dest_x, dest_y, opts, action) do
    if walk_action(game_state) == action and game_state.movement_state != :moving and
         can_move?(game_state),
       do: do_request_move(state, game_state, dest_x, dest_y, opts),
       else: {:noreply, state}
  end

  @doc """
  Walks a delayed walk request: the walk starts if the player may move now,
  else nothing happens.
  """
  @spec handle_delayed_walk(map(), integer(), integer()) :: {:noreply, map()}
  def handle_delayed_walk(%{game_state: game_state} = state, dest_x, dest_y) do
    if can_move?(game_state),
      do: do_request_move(state, game_state, dest_x, dest_y, []),
      else: {:noreply, state}
  end

  # A vendor never walks.
  defp do_request_move(state, %PlayerState{vending_shop: shop}, _dest_x, _dest_y, _opts)
       when shop != nil,
       do: {:noreply, state}

  # A seated player never walks.
  defp do_request_move(state, %PlayerState{action_state: :sitting}, _dest_x, _dest_y, _opts),
    do: {:noreply, state}

  # A request with a path to its own destination stops the player's attack and
  # is walked, toward a random cell instead while the player is confused
  # (`ConfusedWalk`). A random cell the player cannot path to, like the player's
  # own cell, starts no walk.
  defp do_request_move(state, game_state, dest_x, dest_y, opts) do
    with {:ok, map_data} <- MapCache.get(game_state.map_name),
         {:ok, path} <-
           Pathfinding.walk_path(
             map_data,
             {game_state.x, game_state.y},
             {dest_x, dest_y}
           ) do
      {destination, path} = confused_request(game_state, map_data, {dest_x, dest_y}, path)
      walk_request(state, game_state, destination, path, opts)
    else
      {:error, reason} ->
        # An unreachable destination is ignored: nothing is sent and a walk
        # under way continues.
        Logger.debug("Movement refused for player #{game_state.character_id}: #{inspect(reason)}")
        {:noreply, state}
    end
  end

  defp confused_request(game_state, map_data, destination, path) do
    from = {game_state.x, game_state.y}

    case ConfusedWalk.destination(
           :player,
           game_state.character_id,
           game_state.map_name,
           from,
           destination
         ) do
      ^destination ->
        {destination, path}

      # The random cell is a re-path of the walk: only the 14-step rule refuses it.
      random ->
        case Pathfinding.rewalk_path(map_data, from, random) do
          {:ok, random_path} -> {random, random_path}
          {:error, _reason} -> {random, []}
        end
    end
  end

  defp walk_request(state, %{movement_state: movement_state} = game_state, _destination, [], opts)
       when movement_state != :moving,
       do:
         {:noreply, StateCommit.commit(state, maybe_clear_action_intent(game_state, opts, :idle))}

  defp walk_request(state, game_state, {dest_x, dest_y}, path, opts) do
    walking? = game_state.movement_state == :moving
    state = dispatch_movement_intent(state, game_state)

    # A manual move (no combat_initiated:/pickup_initiated: flag) while heading
    # to a target or item cancels that pending intent so the player can walk away.
    game_state = maybe_clear_action_intent(state.game_state, opts)

    # The full per-cell path is walked, never a simplified one: step_delay/3
    # prices one adjacent step, so hopping a collapsed straight segment in a
    # single tick would cross it at many times walk speed, racing far ahead of
    # the client's interpolation (and skipping over warp/trap cells). A walk
    # already under way is redirected when its pending step lands instead of
    # starting a second step chain.
    # A walk start (not a redirect) checks whether to recall the pet.
    if walking? do
      {:noreply, StateCommit.commit(state, %{game_state | walk_target: {dest_x, dest_y}})}
    else
      game_state = start_walk(state, game_state, path, dest_x, dest_y)
      state = clear_landing_correction(state)
      {:noreply, state |> StateCommit.commit(game_state) |> PetMovementHandler.check_recall()}
    end
  end

  defp clear_landing_correction(%{swing_landing: %{correction: cell}} = state) when cell != nil,
    do: %{state | swing_landing: nil}

  defp clear_landing_correction(state), do: state

  defp dispatch_movement_intent(state, game_state) do
    position = %{map: game_state.map_name, x: game_state.x, y: game_state.y}

    case Interpreter.on_movement_intent(:player, game_state.character_id, position) do
      :changed -> StatusManager.recalculate_after_status_change(state)
      :unchanged -> state
    end
  end

  # `next` is the action state left behind: `:moving` when the request starts
  # a walk, `:idle` when it does not.
  defp maybe_clear_action_intent(game_state, opts, next \\ :moving)

  defp maybe_clear_action_intent(%{action_state: :combat_moving} = game_state, opts, next) do
    if Keyword.get(opts, :combat_initiated, false) do
      game_state
    else
      Logger.debug("Player manually moving while in combat, clearing combat intent")
      clear_intent(game_state, &PlayerState.clear_combat_intent/1, next)
    end
  end

  defp maybe_clear_action_intent(%{action_state: :attacking} = game_state, opts, next) do
    if Keyword.get(opts, :combat_initiated, false) do
      game_state
    else
      Logger.debug("Player manually moving while attacking, clearing combat intent")
      clear_intent(game_state, &PlayerState.clear_combat_intent/1, next)
    end
  end

  defp maybe_clear_action_intent(%{action_state: :skill_moving} = game_state, opts, next) do
    if Keyword.get(opts, :skill_initiated, false) do
      game_state
    else
      Logger.debug(
        "Player manually moving while heading to a skill target, clearing skill intent"
      )

      clear_intent(game_state, &PlayerState.clear_skill_intent/1, next)
    end
  end

  defp maybe_clear_action_intent(%{action_state: :moving_to_item} = game_state, opts, next) do
    if Keyword.get(opts, :pickup_initiated, false) do
      game_state
    else
      Logger.debug("Player manually moving while heading to an item, clearing pickup intent")
      clear_intent(game_state, &PlayerState.clear_pickup_intent/1, next)
    end
  end

  # A caster who stood up during a seated ground cast is idle but still casting.
  defp maybe_clear_action_intent(
         %{action_state: action, casting: cast} = game_state,
         _opts,
         :moving
       )
       when action in [:casting, :idle] and not is_nil(cast) do
    {:ok, moving} = PlayerState.transition_to(game_state, :moving)
    moving
  end

  defp maybe_clear_action_intent(game_state, _opts, _next), do: game_state

  defp clear_intent(game_state, clear_fun, next) do
    game_state
    |> clear_fun.()
    |> PlayerState.transition_to(next)
    |> case do
      {:ok, transitioned} -> transitioned
      _ -> game_state
    end
  end

  @doc """
  Whether the player can move now: no status or script block holds it in
  place, its walk delay is over and it is neither seated nor vending. During
  a cast only Exceed Break or Free Cast with a non-guild skill allows walking.
  """
  @spec can_move?(PlayerState.t()) :: boolean()
  def can_move?(%PlayerState{} = game_state) do
    game_state.action_state != :sitting and not PlayerState.vending?(game_state) and
      cast_allows_walk?(game_state) and
      Interpreter.can_move?(:player, game_state.character_id) and
      not ActionBlocks.blocked?(game_state, :move) and
      not PlayerState.walk_delayed?(game_state, HitStop.now())
  end

  @doc """
  Starts the player running for the Running it holds (`Running`'s start): from
  the cell it stands on, it walks the run, or collides, or, unable to move,
  ends Running there.
  """
  @spec handle_run(SessionState.t()) :: {:noreply, SessionState.t()}
  def handle_run(%{game_state: game_state} = state) do
    case current_run(game_state.character_id) do
      %StatusEntry{} = running -> {:noreply, run(state, running)}
      nil -> {:noreply, state}
    end
  end

  @doc """
  Running `generation` ended outside the walk it drove: that walk stops on the
  cell the player stands on.
  """
  @spec handle_run_ended(SessionState.t(), pos_integer()) :: {:noreply, SessionState.t()}
  def handle_run_ended(
        %{game_state: %{running: generation, movement_state: :moving} = game_state} = state,
        generation
      ),
      do: stop_restricted_walk(state, game_state)

  def handle_run_ended(%{game_state: %{running: generation} = game_state} = state, generation),
    do: {:noreply, StateCommit.commit(state, %{game_state | running: nil})}

  def handle_run_ended(state, _generation), do: {:noreply, state}

  @doc """
  The end of a walk delay a run walk went on through: Running starts again
  toward the player's facing at the level of the cast in flight, else 0. A
  Running still held is kept as it is.
  """
  @spec handle_resume_run(SessionState.t()) :: {:noreply, SessionState.t()}
  def handle_resume_run(%{game_state: game_state} = state) do
    %PlayerState{character_id: id} = game_state
    level = if game_state.casting, do: game_state.casting.skill_level, else: 0

    result =
      Interpreter.apply_status(:player, id, :sc_run,
        val1: level,
        val2: game_state.dir,
        val4: 0,
        caster_id: id,
        source_type: :player
      )

    Effect.show(game_state, :self, level, TkRun.definition(), result)

    {:noreply, state}
  end

  @doc """
  Ends the Running the player runs under as its walk stops: the player was still
  running, so Spurt may follow. A player not walking keeps running, as a stop
  then stops nothing. Returns the player and the status events its owning
  session reconciles (`StatusManager.refresh_events/2`).
  """
  @spec end_run(PlayerState.t()) :: {PlayerState.t(), [Interpreter.status_event()]}
  def end_run(%PlayerState{movement_state: :moving} = game_state), do: stop_running(game_state)
  def end_run(game_state), do: {game_state, []}

  defp stop_running(%PlayerState{running: nil} = game_state), do: {game_state, []}

  defp stop_running(%PlayerState{running: generation, character_id: id} = game_state) do
    case current_run(id) do
      %StatusEntry{generation: ^generation} -> {%{game_state | running: nil}, remove_run(id)}
      _ended -> {%{game_state | running: nil}, []}
    end
  end

  # Ends Running in its owner's session: the status events of its end and of
  # the Spurt it may grant, for the session to reconcile.
  defp remove_run(id) do
    spurt = StatusStorage.get_status(:player, id, :sc_spurt)

    {:ok, events} =
      Interpreter.remove_status_with_events(:player, id, :sc_run, owner_refresh: :defer)

    case StatusStorage.get_status(:player, id, :sc_spurt) do
      ^spurt -> events
      _granted -> events ++ [{:sc_spurt, :apply}]
    end
  end

  @doc """
  The stop of a walking caster as its cast ends, before the effect: the walk
  stops on the cell it stands on, ending the Running it drove (`end_run/1`,
  its stat changes counted for the effect), unless the skill keeps the walk
  going. The walk ends there without arriving: an attack, skill or item it
  walked toward is given up. Nearby clients are told at once where the caster
  stopped, the owner from its mailbox (`{:movement, :cast_walk_stopped}`).
  """
  @spec stop_at_cast_end(PlayerState.t(), Definition.t()) :: PlayerState.t()
  def stop_at_cast_end(%PlayerState{movement_state: :moving} = game_state, definition)
      when not definition.keeps_walk,
      do: stop_cast_walk(game_state)

  def stop_at_cast_end(game_state, _definition), do: game_state

  @doc """
  The stop of a walking caster as an item cast begins, once its own checks
  passed: the walk stops on its cell as at a cast's end (`stop_at_cast_end/2`),
  except a run, which goes on into a cast that is not on the ground. A walk
  toward an attack, skill or item target gives way to the cast; a refused cast
  leaves it in place.
  """
  @spec stop_at_cast_begin(PlayerState.t(), Active.target()) :: PlayerState.t()
  def stop_at_cast_begin(%PlayerState{} = game_state, target) do
    game_state
    |> stop_walk_at_cast_begin(target)
    |> leave_walk_action()
  end

  defp stop_walk_at_cast_begin(%{movement_state: :moving, running: nil} = game_state, _target),
    do: stop_cast_walk(game_state)

  defp stop_walk_at_cast_begin(%{movement_state: :moving} = game_state, {:ground, _x, _y}),
    do: stop_cast_walk(game_state)

  defp stop_walk_at_cast_begin(game_state, _target), do: game_state

  defp leave_walk_action(%{action_state: action} = game_state)
       when action in [:moving, :combat_moving, :skill_moving, :moving_to_item] do
    case PlayerState.transition_to(game_state, :idle) do
      {:ok, idle} -> idle
      {:error, _reason} -> game_state
    end
  end

  defp leave_walk_action(game_state), do: game_state

  defp stop_cast_walk(game_state) do
    {ended, events} = end_run(game_state)

    stopped =
      ended
      |> PlayerState.stop_walking()
      |> PlayerCaster.refresh_status_events(events)
      |> leave_walk_action()

    send(self(), {:movement, :cast_walk_stopped})
    Movement.mark_dirty(stopped.map_name, :player, stopped.character_id, 0)
    packet = %MoveStop{gid: stopped.character_id, x: stopped.x, y: stopped.y}
    broadcast_stop_to_nearby(stopped, packet)
    stopped
  end

  @doc """
  The owner's side of a walk a cast stopped (`stop_at_cast_end/2`,
  `stop_at_cast_begin/2`): its client is told the cell it stands on, unless a
  walk it asked for since is under way, and its position is saved.
  """
  @spec handle_cast_walk_stopped(SessionState.t()) :: {:noreply, SessionState.t()}
  def handle_cast_walk_stopped(%{game_state: game_state} = state) do
    %PlayerState{character_id: id, x: x, y: y} = game_state

    if game_state.movement_state == :standing,
      do: MessageRouter.send_to(state.connection_pid, %MoveStop{gid: id, x: x, y: y})

    {map, saved_x, saved_y} = PlayerState.saved_point(game_state, Handoff.flag_reader(state))
    CharacterPersistence.update_position(id, saved_x, saved_y, map, async: true)
    {:noreply, state}
  end

  @doc """
  Stops a walk in progress on its cell, ending the Running it drove, and
  commits the standing state: what a sit or stand request does first, and what
  a push a wall shortens to nothing does.
  """
  @spec stop_for_action(SessionState.t()) :: SessionState.t()
  def stop_for_action(%{game_state: %{movement_state: :moving}} = state) do
    {:noreply, stopped} = handle_force_stop_movement(state)
    stopped
  end

  def stop_for_action(state), do: state

  defp current_run(id), do: StatusStorage.get_status(:player, id, :sc_run)

  # One run from the cell the player stands on: a player that cannot move ends
  # Running there; otherwise it walks the run or collides.
  defp run(%{game_state: game_state} = state, %StatusEntry{} = running) do
    if can_move?(game_state) do
      case Running.path(game_state.map_name, {game_state.x, game_state.y}, running.val2) do
        {:ok, cells} -> walk_run(state, running, cells)
        :blocked -> collide(state, running)
      end
    else
      events = remove_run(game_state.character_id)
      state |> halt_running() |> StatusManager.refresh_events(events)
    end
  end

  # The run walks to its farthest cell, or, when that walk cannot start, to the
  # next nearer one; a run no walk can take collides.
  defp walk_run(%{game_state: game_state} = state, running, cells) do
    route =
      cells
      |> Enum.with_index(1)
      |> Enum.reverse()
      |> Enum.find_value(&run_route(game_state, cells, &1))

    case route do
      {destination, path} -> start_running(state, running, destination, path)
      nil -> collide(state, running)
    end
  end

  # A confused runner walks to a random cell about as far instead, along a
  # straight walk to it.
  defp run_route(game_state, cells, {destination, count}) do
    %PlayerState{character_id: id, map_name: map_name, x: x, y: y} = game_state

    case ConfusedWalk.destination(:player, id, map_name, {x, y}, destination) do
      ^destination ->
        {destination, Enum.take(cells, count)}

      random ->
        with {:ok, map_data} <- MapCache.get(map_name),
             {:ok, [_ | _] = path} <- Pathfinding.find_path(map_data, {x, y}, random, easy: true) do
          {random, path}
        else
          _no_walk -> nil
        end
    end
  end

  defp start_running(%{game_state: game_state} = state, running, {dest_x, dest_y}, path) do
    generation = running.generation

    :ok =
      StatusStorage.update_status(:player, game_state.character_id, :sc_run, fn
        %StatusEntry{generation: ^generation} = entry -> %{entry | val4: 1}
        entry -> entry
      end)

    walking = start_walk(state, %{game_state | running: generation}, path, dest_x, dest_y)
    state |> StateCommit.commit(walking) |> PetMovementHandler.check_recall()
  end

  # A run that cannot go on: the player stops running, Running ends without
  # Spurt, and the player is blown back from its
  # facing as far as Running knocks back, the collision mark shown meanwhile.
  defp collide(%{game_state: %PlayerState{character_id: id}} = state, _running) do
    :ok = StatusDisplay.show_icon(:player, id, :ting, true)
    :ok = Running.stop_running(:player, id)
    events = remove_run(id)
    bounced = state |> halt_running() |> bounce() |> StatusManager.refresh_events(events)
    :ok = StatusDisplay.show_icon(:player, id, :ting, false)
    bounced
  end

  # A run's own push is no attack: siege ground lets it through, and only
  # no-knockback gear or a classic Basilica holds the player in place.
  defp bounce(%{game_state: game_state} = state) do
    %PlayerState{character_id: id, map_name: map_name, x: x, y: y} = game_state
    {dx, dy} = Geometry.facing_delta(game_state.dir)
    unit = {:player, id}
    opts = [offensive: false]

    if CombatKnockback.blow_resisted?(unit, PlayerState, game_state, opts) do
      state
    else
      state = %{state | step_action: nil}
      distance = TkRun.definition().knockback

      case CombatKnockback.blow_landing(
             unit,
             PlayerState,
             game_state,
             {x, y, map_name},
             {x + dx, y + dy},
             distance,
             opts
           ) do
        {^x, ^y} ->
          state

        {dst_x, dst_y} ->
          {:noreply, displaced} = handle_displacement(state, x, y, map_name, dst_x, dst_y)
          displaced
      end
    end
  end

  # A run that ends where the player stands: a walk under way stops there.
  defp halt_running(%{game_state: %PlayerState{movement_state: :moving}} = state) do
    {:noreply, finished} = finish_walk(%{state | game_state: %{state.game_state | running: nil}})
    finished
  end

  defp halt_running(%{game_state: game_state} = state),
    do: StateCommit.commit(state, %{game_state | running: nil})

  @doc """
  Stops a walking player that a damaging hit stopped (`HitStop`): it finishes
  the step it is taking when at most half of it is left, else it stays on its
  cell. The caller has already ruled out endure.
  """
  @spec handle_hit_stop(SessionState.t()) :: {:noreply, SessionState.t()}
  def handle_hit_stop(%{game_state: %{movement_state: :moving} = game_state} = state) do
    HitStop.cancel(game_state.pending_step)
    {game_state, events} = end_run(%{game_state | walk_target: nil})
    {:noreply, stopped} = hit_stop(%{state | game_state: game_state}, game_state)
    {:noreply, StatusManager.refresh_events(stopped, events)}
  end

  def handle_hit_stop(state), do: {:noreply, state}

  defp hit_stop(state, game_state) do
    with {:finish_step, [next | _rest]} <-
           {HitStop.plan(game_state.pending_step, HitStop.now()), game_state.walk_path},
         true <- segment_traversable?(game_state.map_name, {game_state.x, game_state.y}, next) do
      {:noreply, stepped} = step_player(state, game_state, next, [])
      publish_stop(stepped)
      {:noreply, stepped}
    else
      _stay -> handle_force_stop_movement(state)
    end
  end

  @doc """
  Gives the player a skill's walk delay of `duration` ms (Guard's block): it
  may not walk until the delay ends, and a walk in progress stops as a hit
  stop does, an attack chase resuming one millisecond after the delay. A 1 ms
  delay stops a walk on its cell instead. A run walk goes on through a longer
  delay, and Running starts again as the delay ends (`handle_resume_run/1`). A
  delay already running past `duration` is kept and stops nothing.
  """
  @spec handle_walk_delay(SessionState.t(), pos_integer()) :: {:noreply, SessionState.t()}
  def handle_walk_delay(%{game_state: game_state} = state, duration) do
    now = HitStop.now()

    cond do
      PlayerState.walk_delayed?(game_state, now + duration) ->
        {:noreply, state}

      duration == 1 ->
        delayed = PlayerState.apply_walk_delay(game_state, duration, now)
        {:noreply, stopped} = handle_force_stop_movement(%{state | game_state: delayed})
        {:noreply, StateCommit.commit(stopped, stopped.game_state)}

      game_state.running != nil and game_state.movement_state == :moving ->
        SessionTimers.send_after({:movement, :resume_run}, duration)
        delayed = PlayerState.apply_walk_delay(game_state, duration, now)
        {:noreply, StateCommit.commit(state, delayed)}

      true ->
        chase = chase_target(game_state)
        delayed = PlayerState.apply_walk_delay(game_state, duration, now)
        {:noreply, stopped} = handle_hit_stop(%{state | game_state: delayed})

        if chase,
          do: SessionTimers.send_after({:combat, {:auto_attack, chase}}, duration + 1)

        {:noreply, StateCommit.commit(stopped, stopped.game_state)}
    end
  end

  defp chase_target(%{movement_state: :moving, action_state: :combat_moving} = game_state),
    do: game_state.combat_target_id

  defp chase_target(_game_state), do: nil

  @doc """
  Stops a walking player on its cell, ending the Running it drove. The standing
  state is committed and queued for the observers' next snapshot before the
  player and nearby clients get its position fixed. A standing player is left
  alone.
  """
  @spec handle_force_stop_movement(SessionState.t()) :: {:noreply, SessionState.t()}
  def handle_force_stop_movement(%{game_state: %{movement_state: :moving}} = state),
    do: {:noreply, halt(state)}

  def handle_force_stop_movement(state), do: {:noreply, state}

  @doc "Publishes the authoritative stop packet without mutating player state."
  @spec publish_force_stop_movement(SessionState.t()) :: :ok
  def publish_force_stop_movement(%{
        game_state: %{movement_state: :moving} = game_state,
        connection_pid: connection_pid
      }) do
    send_move_stop(game_state, connection_pid)
  end

  def publish_force_stop_movement(%SessionState{}), do: :ok

  @doc """
  Halts a living player where it stands (a status's forced stop): a walk in
  progress ends on its current cell, Running ends even for a player its run
  left standing, and the player and nearby clients get its position fixed even
  when it was standing. The standing state is committed
  and queued for the observers' next snapshot before the stop is sent. A dead
  player is left alone.
  """
  @spec handle_force_stop(SessionState.t()) :: {:noreply, SessionState.t()}
  def handle_force_stop(%SessionState{game_state: game_state} = state) do
    if Unit.living?(game_state),
      do: {:noreply, halt(state)},
      else: {:noreply, state}
  end

  defp halt(%{game_state: game_state} = state) do
    {ended, events} = stop_running(game_state)
    stopped = StateCommit.commit(state, PlayerState.stop_walking(ended))
    Movement.mark_dirty(game_state.map_name, :player, game_state.character_id, 0)
    send_move_stop(stopped.game_state, state.connection_pid)
    StatusManager.refresh_events(stopped, events)
  end

  defp send_move_stop(game_state, connection_pid) do
    packet = %MoveStop{
      gid: game_state.character_id,
      x: game_state.x,
      y: game_state.y
    }

    MessageRouter.send_to(connection_pid, packet)
    broadcast_stop_to_nearby(game_state, packet)
  end

  @doc """
  Rejects offensive knockback on current castle ground before displacement
  commit. A knockback that lands ends any skill use the player remembered. A
  knockback a wall keeps on the player's own cell only ends that skill use
  and stops the walk, Running included.
  """
  @spec handle_knockback(
          integer(),
          integer(),
          String.t(),
          integer(),
          integer(),
          SessionState.t()
        ) :: {:noreply, SessionState.t()}
  def handle_knockback(expected_x, expected_y, map_name, x, y, %SessionState{} = state) do
    cond do
      Rules.ground?(state.game_state.map_name) ->
        {:noreply, state}

      {x, y} == {expected_x, expected_y} ->
        {:noreply, stop_blown_in_place(state, {x, y, map_name})}

      true ->
        handle_displacement(%{state | step_action: nil}, expected_x, expected_y, map_name, x, y)
    end
  end

  defp stop_blown_in_place(%{game_state: game_state} = state, expected) do
    if Unit.living?(game_state) and {game_state.x, game_state.y, game_state.map_name} == expected,
      do: stop_blown(state),
      else: state
  end

  @doc """
  Resolves a push asked for with `Knockback.request_blow/5` from the cell the
  player stands on now and commits it as a knockback. A request made on
  another map or before the player's last warp or death (its
  `deferred_epoch`), one arriving while a warp or map load is pending, or one
  the player resists, leaves the player where it is.
  """
  @spec handle_blow(
          {String.t(), non_neg_integer()},
          {integer(), integer()},
          non_neg_integer(),
          keyword(),
          SessionState.t()
        ) :: {:noreply, SessionState.t()}
  def handle_blow(
        {map_name, epoch},
        from,
        distance,
        opts,
        %SessionState{
          game_state:
            %PlayerState{map_name: map_name, deferred_epoch: epoch, pending_map_load: nil} =
              game_state
        } = state
      ) do
    %PlayerState{character_id: id, x: x, y: y} = game_state
    position = {x, y, map_name}
    unit = {:player, id}

    case CombatKnockback.blow_landing(
           unit,
           PlayerState,
           game_state,
           position,
           from,
           distance,
           opts
         ) do
      {^x, ^y} -> {:noreply, stop_unpushed(state, distance, opts)}
      {dst_x, dst_y} -> handle_knockback(x, y, map_name, dst_x, dst_y, state)
    end
  end

  def handle_blow(_stamp, _from, _distance, _opts, %SessionState{} = state),
    do: {:noreply, state}

  @doc """
  Turns the player to `dir` where it stands. A turn requested on another map
  or before the player's last warp or death (its `deferred_epoch`) is dropped.
  """
  @spec handle_turn({String.t(), non_neg_integer()}, 0..7, SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_turn(
        {map_name, epoch},
        dir,
        %SessionState{
          game_state: %PlayerState{map_name: map_name, deferred_epoch: epoch} = game_state
        } = state
      ) do
    turned = PlayerState.update_direction(game_state, dir)
    :ok = Movement.turn(:player, turned.character_id, turned, map_name)
    {:noreply, %{state | game_state: turned}}
  end

  def handle_turn(_stamp, _dir, %SessionState{} = state), do: {:noreply, state}

  # A push a wall shortens to nothing still lands on a player that does not
  # resist it: it ends any skill use the player remembered and stops its walk.
  defp stop_unpushed(%{game_state: game_state} = state, distance, opts) when distance > 0 do
    if CombatKnockback.blow_resisted?(
         {:player, game_state.character_id},
         PlayerState,
         game_state,
         opts
       ) do
      state
    else
      stop_blown(state)
    end
  end

  defp stop_unpushed(state, _distance, _opts), do: state

  defp stop_blown(state), do: stop_for_action(%{state | step_action: nil})

  @doc """
  A push the player's own session runs on itself, from the cell it stands on
  now: `handle_blow/5` stamped with its current map and epoch. While the
  client is loading, only the coordinates move; the player enters the map
  at the final landing cell, which the node running that map answers.
  """
  @spec handle_own_blow({integer(), integer()}, non_neg_integer(), keyword(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_own_blow(
        from,
        distance,
        opts,
        %SessionState{game_state: %PlayerState{pending_map_load: nil} = game_state} = state
      ),
      do:
        handle_blow({game_state.map_name, game_state.deferred_epoch}, from, distance, opts, state)

  def handle_own_blow(
        from,
        distance,
        opts,
        %SessionState{game_state: game_state} = state
      ) do
    %PlayerState{character_id: id, x: x, y: y, map_name: map_name} = game_state

    if Unit.living?(game_state) do
      {dst_x, dst_y} =
        if CombatKnockback.blow_resisted?({:player, id}, PlayerState, game_state, opts),
          do: {x, y},
          else: detached_landing({x, y, map_name}, from, distance)

      {:noreply, StateCommit.commit(state, PlayerState.update_position(game_state, dst_x, dst_y))}
    else
      {:noreply, state}
    end
  end

  # A map no node runs any more moves nobody.
  defp detached_landing({x, y, map_name} = position, from, distance) do
    args = [position, from, distance]

    case Owner.call(map_name, CombatKnockback, :blown_cell, args, kind: :read, timeout: 1_000) do
      {:ok, landing} -> landing
      {:error, :map_unavailable} -> {x, y}
    end
  end

  @doc """
  Commits displacement only when the live session still matches its expected
  cell. The landing cell is checked like a step: trigger areas left are
  dropped, then the warp underfoot or the NPC trigger areas fire.
  """
  @spec handle_displacement(
          SessionState.t(),
          integer(),
          integer(),
          String.t(),
          integer(),
          integer()
        ) :: {:noreply, SessionState.t()}
  def handle_displacement(state, expected_x, expected_y, map_name, x, y),
    do: displace(state, {expected_x, expected_y, map_name}, {x, y}, false)

  @doc """
  Repositions the player without a path check (Ankle Snare's pull):
  `handle_displacement/6`, then, unless a warp fired, the pet check with
  `checkpath` false.
  """
  @spec handle_movepos(
          SessionState.t(),
          integer(),
          integer(),
          String.t(),
          integer(),
          integer()
        ) :: {:noreply, SessionState.t()}
  def handle_movepos(state, expected_x, expected_y, map_name, x, y),
    do: displace(state, {expected_x, expected_y, map_name}, {x, y}, true)

  defp displace(state, {expected_x, expected_y, map_name}, {x, y}, movepos?) do
    game_state = state.game_state

    if Unit.living?(game_state) and
         {game_state.x, game_state.y, game_state.map_name} == {expected_x, expected_y, map_name} and
         Cell.traversable?(map_name, x, y) do
      {game_state, events} = end_run(game_state)

      game_state =
        game_state
        |> PlayerState.stop_walking()
        |> PlayerState.update_position(x, y)

      Movement.set_position(:player, game_state.character_id, game_state, map_name)
      broadcast_displacement(game_state.character_id, map_name, x, y)

      state = StatusManager.refresh_events(%{state | game_state: game_state}, events)
      {:noreply, if(movepos?, do: land(state, false, &elem(&1, 1)), else: touch_landing(state))}
    else
      {:noreply, state}
    end
  end

  @doc """
  The landing of an instant move on the cell the player now stands on: the
  trigger areas left are dropped, then the touch check runs (`retouch/2`),
  then, unless the player is leaving the map, the pet check (`checkpath`
  false slides a pet that cannot path to the owner) and `continue`. `opts`
  go to `retouch/3`.
  """
  @spec land(SessionState.t(), boolean(), continuation(), keyword()) :: SessionState.t()
  def land(%SessionState{} = state, checkpath, continue, opts \\ []) do
    state
    |> TouchHandler.leave_areas()
    |> retouch(
      fn
        {:landed, landed} ->
          continue.({:landed, PetMovementHandler.slide_to_owner(landed, checkpath)})

        warped ->
          continue.(warped)
      end,
      opts
    )
  end

  defp touch_landing(state),
    do: state |> TouchHandler.leave_areas() |> retouch(&elem(&1, 1))

  defp broadcast_displacement(unit_id, map_name, x, y) do
    packet = %Knockback{unit_id: unit_id, dst_x: x, dst_y: y}
    Broadcast.to_in_range(map_name, x, y, Config.view_range(), packet)
  end

  defp broadcast_stop_to_nearby(game_state, packet) do
    Broadcast.to_in_range(
      game_state.map_name,
      game_state.x,
      game_state.y,
      game_state.view_range,
      packet,
      exclude_id: game_state.character_id
    )
  end

  @doc """
  Updates visibility for nearby players when a player's position changes.
  This function is public so it can be used by PlayerSession for non-movement visibility updates.
  """
  def handle_visibility_update(game_state) do
    players_in_range =
      SpatialIndex.get_players_in_range(
        game_state.map_name,
        game_state.x,
        game_state.y,
        game_state.view_range
      )

    new_visible = MapSet.new(players_in_range)
    old_visible = game_state.visible_players

    # Find who entered and left view
    now_visible = MapSet.difference(new_visible, old_visible)
    now_hidden = MapSet.difference(old_visible, new_visible)

    # Send spawn packets for newly visible players
    Enum.each(now_visible, fn other_id ->
      if other_id != game_state.character_id do
        # Update visibility ETS
        SpatialIndex.update_visibility(game_state.character_id, other_id, true)

        # Send spawn packet to us about them
        send_spawn_packet_about(game_state.character_id, other_id)

        # Send spawn packet to them about us
        send_spawn_packet_about(other_id, game_state.character_id)
      end
    end)

    # Send despawn packets for now hidden players
    Enum.each(now_hidden, fn other_id ->
      if other_id != game_state.character_id do
        # Update visibility ETS
        SpatialIndex.update_visibility(game_state.character_id, other_id, false)

        # Send vanish packet to us
        send_vanish_packet_to(game_state.character_id, other_id)

        # Send vanish packet to them
        send_vanish_packet_to(other_id, game_state.character_id)
      end
    end)

    # Handle mob visibility - use consistent map naming
    # Both players and mobs should use the same map name format
    mobs_in_range =
      SpatialIndex.get_units_in_range(
        :mob,
        game_state.map_name,
        game_state.x,
        game_state.y,
        game_state.view_range
      )

    new_visible_mobs = MapSet.new(mobs_in_range)
    old_visible_mobs = game_state.visible_mobs

    # Find which mobs entered and left view
    now_visible_mobs = MapSet.difference(new_visible_mobs, old_visible_mobs)
    now_hidden_mobs = MapSet.difference(old_visible_mobs, new_visible_mobs)

    # Send spawn packets for newly visible mobs.
    broadcast_new_mob_spawns(game_state, now_visible_mobs)

    # Send despawn packets for now hidden mobs
    Enum.each(now_hidden_mobs, fn mob_id ->
      send_mob_vanish_packet_to(game_state.character_id, mob_id)
    end)

    homunculi_in_range =
      SpatialIndex.get_homunculi_in_range(
        game_state.map_name,
        game_state.x,
        game_state.y,
        game_state.view_range
      )

    new_visible_homunculi = MapSet.new(homunculi_in_range)

    new_visible_homunculi
    |> MapSet.difference(game_state.visible_homunculi)
    |> Enum.each(&send_homunculus_spawn_packet_to(game_state.character_id, &1))

    game_state.visible_homunculi
    |> MapSet.difference(new_visible_homunculi)
    |> Enum.each(&HomunculusSpawnView.send_despawn(game_state.character_id, &1))

    new_visible_pets =
      game_state.map_name
      |> SpatialIndex.get_pets_in_range(
        game_state.x,
        game_state.y,
        game_state.view_range
      )
      |> MapSet.new()

    new_visible_pets
    |> MapSet.difference(game_state.visible_pets)
    |> Enum.each(&send_pet_spawn_packet_to(game_state.character_id, &1))

    game_state.visible_pets
    |> MapSet.difference(new_visible_pets)
    |> Enum.each(&PetSpawnView.send_despawn(game_state.character_id, &1))

    # Handle warp visibility — static NPC warp entities are not spatial-indexed
    # (few per map; held per-map in `Npc.Warps`). Diff against `visible_warps`
    # using the same view square as the mob path (`SpatialIndex.get_units_in_range`).
    # A disabled, hidden or cloaked warp (`Npc.Session.visible?/1`) is left out,
    # as for script NPCs below.
    warps_on_map =
      case Warps.for_map(game_state.map_name) do
        {:ok, list} -> list
        :error -> []
      end

    warps_in_range =
      Enum.filter(warps_on_map, fn warp ->
        Geometry.chebyshev_distance(game_state.x, game_state.y, warp.x, warp.y) <=
          game_state.view_range and NpcSession.visible?(warp)
      end)

    warps_by_id = Map.new(warps_in_range, &{Warp.Registry.entity_id(&1), &1})

    new_visible_warps =
      StaticEntity.diff_visibility(
        warps_by_id,
        game_state.visible_warps,
        &send_warp_spawn_packet_to(game_state.character_id, &1),
        &send_warp_vanish_packet_to(game_state.character_id, &1)
      )

    # Handle static NPC visibility — same model as warps: registered placements
    # are held statically (in `Npc.Registry`), not spatial-indexed, and diffed
    # against `visible_npcs` by the `view_range` square. A disabled, hidden or
    # cloaked NPC (`Npc.Session.visible?/1`) and an invisible event NPC
    # (`Npc.Packets.visible?/1`, a `-1` sprite touch area) are filtered out
    # here, so the diff never sends a spawn for one and drops it from
    # `visible_npcs` (as a vanish, if the player already had it visible) the
    # moment it stops qualifying — the flag flip itself is broadcast
    # immediately by `Npc.Session`, so a player standing still doesn't have to
    # wait for this diff to notice. Boss tombs (`Npc.Tomb`) are diffed with them.
    npcs_in_range =
      Enum.filter(
        Tomb.for_map(game_state.map_name) ++ NpcRegistry.live_on(game_state.map_name),
        &npc_visible_to?(&1, game_state)
      )

    npcs_by_id =
      Map.new(npcs_in_range, fn {_module, placement} = entry ->
        {NpcRegistry.entity_id(placement), entry}
      end)

    new_visible_npcs =
      StaticEntity.diff_visibility(
        npcs_by_id,
        game_state.visible_npcs,
        &send_npc_spawn_packet_to(game_state.character_id, &1),
        &send_npc_vanish_packet_to(game_state.character_id, &1)
      )

    # Handle static shop visibility — same model as warps: shop placements are
    # held per-map in `Npc.Shops`, not spatial-indexed, and diffed against
    # `visible_shops` by the `view_range` square.
    shops_on_map =
      case Shops.for_map(game_state.map_name) do
        {:ok, list} -> list
        :error -> []
      end

    shops_in_range =
      Enum.filter(shops_on_map, fn shop ->
        Geometry.chebyshev_distance(game_state.x, game_state.y, shop.x, shop.y) <=
          game_state.view_range and NpcSession.visible?(shop)
      end)

    shops_by_id = Map.new(shops_in_range, &{Shop.Registry.entity_id(&1), &1})

    new_visible_shops =
      StaticEntity.diff_visibility(
        shops_by_id,
        game_state.visible_shops,
        &send_shop_spawn_packet_to(game_state.character_id, &1),
        &send_shop_vanish_packet_to(game_state.character_id, &1)
      )

    # Handle ground-item visibility — items live in the Coordinator-owned
    # `GroundItemStore` (clean map keying), not the spatial index, and are diffed
    # against `visible_items` so a player sees items already lying on the map when
    # they walk into range and stops seeing them when they leave.
    items_by_id =
      game_state.map_name
      |> GroundItemStore.query_in_range(game_state.x, game_state.y, game_state.view_range)
      |> Map.new(&{&1.id, &1})

    new_visible_items =
      StaticEntity.diff_visibility(
        items_by_id,
        game_state.visible_items,
        &send_item_spawn_packet_to(game_state.character_id, &1),
        &send_item_vanish_packet_to(game_state.character_id, &1)
      )

    new_visible_skill_units = update_skill_unit_visibility(game_state)

    # Update game state with new visibility info
    # Keep last_visibility_cell for potential optimization later
    current_cell = {div(game_state.x, 8), div(game_state.y, 8)}

    updated_game_state = %{
      game_state
      | visible_players: new_visible,
        visible_mobs: new_visible_mobs,
        visible_homunculi: new_visible_homunculi,
        visible_pets: new_visible_pets,
        visible_warps: new_visible_warps,
        visible_npcs: new_visible_npcs,
        visible_shops: new_visible_shops,
        visible_items: new_visible_items,
        visible_skill_units: new_visible_skill_units,
        last_visibility_cell: current_cell
    }

    UnitRegistry.update_unit_state(
      :player,
      updated_game_state.character_id,
      updated_game_state
    )

    record_visibility(updated_game_state)
    updated_game_state
  end

  defp record_visibility(player) do
    if Metrics.enabled?(), do: Metrics.record(:"aesir.visibility.entities", nearby_count(player))
  end

  defp nearby_count(player) do
    self_count = if MapSet.member?(player.visible_players, player.character_id), do: 1, else: 0

    MapSet.size(player.visible_players) - self_count + MapSet.size(player.visible_mobs) +
      MapSet.size(player.visible_homunculi) + MapSet.size(player.visible_pets) +
      MapSet.size(player.visible_npcs) + MapSet.size(player.visible_shops) +
      MapSet.size(player.visible_warps) + MapSet.size(player.visible_items) +
      MapSet.size(player.visible_skill_units)
  end

  defp update_skill_unit_visibility(game_state) do
    visible_groups =
      game_state.map_name
      |> SkillUnit.in_range(
        game_state.x,
        game_state.y,
        game_state.view_range,
        game_state.character_id,
        game_state.party_id
      )
      |> MapSet.new(& &1.group_id)

    enter_ids = visible_groups |> MapSet.difference(game_state.visible_skill_units) |> Enum.sort()
    leave_ids = game_state.visible_skill_units |> MapSet.difference(visible_groups) |> Enum.sort()

    if enter_ids == [] and leave_ids == [] do
      visible_groups
    else
      SkillUnitManager.sync_view(game_state.character_id, enter_ids, leave_ids)
    end
  end

  defp send_spawn_packet_about(to_char_id, about_char_id) do
    # Get the player session for the target
    case UnitRegistry.get_player_pid(to_char_id) do
      {:ok, pid} ->
        PlayerSession.notify_entered_view(pid, about_char_id)

      {:error, :not_found} ->
        :ok
    end
  end

  defp send_vanish_packet_to(to_char_id, about_char_id) do
    # Get the player session for the target and the account_id of the vanishing player
    with {:ok, to_pid} <- UnitRegistry.get_player_pid(to_char_id),
         {:ok, {_about_pid, about_account_id}} <-
           UnitRegistry.get_player_with_account(about_char_id) do
      PlayerSession.notify_left_view(to_pid, about_char_id, about_account_id)
    else
      _ -> :ok
    end
  end

  # The observer is this session, so its intravision flag (reveal concealed mobs)
  # comes straight off game_state; only read it when there is a mob to spawn.
  defp broadcast_new_mob_spawns(game_state, now_visible_mobs) do
    if Enum.empty?(now_visible_mobs) do
      :ok
    else
      reveal_concealed? = PlayerState.intravision?(game_state)

      Enum.each(now_visible_mobs, fn mob_id ->
        send_mob_spawn_packet_to(game_state.character_id, mob_id, reveal_concealed?)
      end)
    end
  end

  defp send_mob_spawn_packet_to(to_char_id, mob_id, reveal_concealed?) do
    # Get the player session and mob data
    with {:ok, to_pid} <- UnitRegistry.get_player_pid(to_char_id),
         {:ok, {_module, mob_state, _pid}} <- UnitRegistry.get_unit(:mob, mob_id) do
      %{
        body_state: body_state,
        health_state: health_state,
        effect_state: effect_state,
        virtue: virtue
      } =
        StatusDisplay.spawn_state(:mob, mob_state.instance_id)

      # Create mob spawn packet
      mob_packet = %UnitSpawn{
        object_type: ObjectType.mob(),
        aid: mob_state.instance_id,
        gid: mob_state.instance_id,
        speed: mob_state.calculated.speed,
        body_state: body_state,
        health_state: health_state,
        effect_state: effect_state,
        virtue: virtue,
        # Mob sprite ID
        job: mob_state.mob_id,
        head: 0,
        weapon: 0,
        shield: 0,
        accessory: 0,
        accessory2: 0,
        accessory3: 0,
        head_palette: 0,
        body_palette: 0,
        head_dir: 0,
        robe: 0,
        guild_id: 0,
        sex: 0,
        x: mob_state.x,
        y: mob_state.y,
        dir: mob_state.dir,
        clevel: MobState.get_level(mob_state),
        max_hp: mob_state.calculated.max_hp,
        hp: mob_state.hp,
        is_boss: MobState.is_boss?(mob_state),
        name: MobState.display_name(mob_state),
        moving: false
      }

      GenServer.cast(to_pid, {:send_packet, Concealment.reveal(mob_packet, reveal_concealed?)})

      :mob
      |> StatusDisplay.active_icons(mob_state.instance_id)
      |> Enum.each(&Broadcast.to_player(to_char_id, &1))
    else
      _ -> :ok
    end
  end

  defp send_pet_spawn_packet_to(to_char_id, gid) do
    case UnitRegistry.get_unit(:pet, gid) do
      {:ok, {_module, pet, _pid}} -> PetSpawnView.send_spawn(to_char_id, pet)
      {:error, :not_found} -> :ok
    end
  end

  defp send_homunculus_spawn_packet_to(to_char_id, gid) do
    case UnitRegistry.get_unit(:homunculus, gid) do
      {:ok, {_module, homunculus, _pid}} -> HomunculusSpawnView.send_spawn(to_char_id, homunculus)
      {:error, :not_found} -> :ok
    end
  end

  defp send_mob_vanish_packet_to(to_char_id, mob_id) do
    # Get the player session
    case UnitRegistry.get_player_pid(to_char_id) do
      {:ok, to_pid} ->
        vanish_packet = %UnitDespawn{
          gid: mob_id,
          reason: DespawnReason.out_of_sight()
        }

        GenServer.cast(to_pid, {:send_packet, vanish_packet})

      {:error, :not_found} ->
        :ok
    end
  end

  defp send_warp_spawn_packet_to(to_char_id, %Warp{} = warp) do
    case UnitRegistry.get_player_pid(to_char_id) do
      {:ok, to_pid} ->
        GenServer.cast(to_pid, {:send_packet, NpcPackets.warp_spawn_packet(warp)})

      {:error, :not_found} ->
        :ok
    end
  end

  defp send_warp_vanish_packet_to(to_char_id, warp_entity_id) do
    case UnitRegistry.get_player_pid(to_char_id) do
      {:ok, to_pid} ->
        vanish_packet = %UnitDespawn{
          gid: warp_entity_id,
          reason: DespawnReason.out_of_sight()
        }

        GenServer.cast(to_pid, {:send_packet, vanish_packet})

      {:error, :not_found} ->
        :ok
    end
  end

  @doc "Invalidate one placement, resolving its pose on receipt rather than replaying an old spawn."
  @spec refresh_placement(SessionState.t(), integer(), MoveTarget.t(), :old | :new) ::
          SessionState.t()
  def refresh_placement(
        %{game_state: player} = state,
        char_id,
        {kind, gid, map} = target,
        audience
      ) do
    with %{character_id: ^char_id, map_name: ^map} <- player,
         {:ok, pid} when pid == self() <- UnitRegistry.get_player_pid(char_id),
         {:ok, {_, _, ^map}} <- SpatialIndex.get_unit_position(:player, char_id),
         {:ok, p} <- Relocation.read(target) do
      key = visible_set(kind)
      visible = Map.fetch!(player, key)
      # A direct reveal can reach an old observer between visibility scans.
      if audience == :old or MapSet.member?(visible, gid),
        do: send_npc_vanish_packet_to(char_id, gid)

      updated =
        if show_placement(player, p, gid),
          do: MapSet.put(visible, gid),
          else: MapSet.delete(visible, gid)

      %{state | game_state: Map.replace!(player, key, updated)}
    else
      _ -> state
    end
  end

  defp visible_set(:script), do: :visible_npcs
  defp visible_set(:shop), do: :visible_shops
  defp visible_set(:warp), do: :visible_warps

  defp show_placement(player, %Placement{} = p, gid) do
    with {:ok, {module, _}} <- NpcRegistry.base_for_unit(gid),
         true <- npc_visible_to?({module, p}, player) do
      send_npc_spawn_packet_to(player.character_id, {module, p})
      true
    else
      _ -> false
    end
  end

  defp show_placement(player, p, _gid) do
    if Geometry.chebyshev_distance(player.x, player.y, p.x, p.y) <= player.view_range and
         NpcSession.visible?(p) do
      case p do
        %Warp{} -> send_warp_spawn_packet_to(player.character_id, p)
        %Shop{} -> send_shop_spawn_packet_to(player.character_id, p)
      end

      true
    end
  end

  # Whether the player at `game_state` should currently see `entry`'s NPC: it
  # has to stand on the player's map, inside the view range square, be enabled,
  # unhidden and uncloaked, and have a client view at all (not an invisible event NPC).
  @spec npc_visible_to?(NpcRegistry.entry(), PlayerState.t()) :: boolean()
  defp npc_visible_to?({_module, placement} = entry, game_state) do
    placement.map == game_state.map_name and
      Geometry.chebyshev_distance(game_state.x, game_state.y, placement.x, placement.y) <=
        game_state.view_range and
      NpcSession.visible?(NpcRegistry.entity_id(placement)) and
      NpcPackets.visible?(entry)
  end

  defp send_npc_spawn_packet_to(to_char_id, {_module, %Placement{} = placement} = entry) do
    with %UnitSpawn{} = packet <- NpcPackets.spawn_packet(entry),
         {:ok, to_pid} <- UnitRegistry.get_player_pid(to_char_id) do
      GenServer.cast(to_pid, {:send_packet, packet})

      with {:ok, room} <- WaitingRoom.get(NpcRegistry.entity_id(placement)),
           do: GenServer.cast(to_pid, {:send_packet, WaitingRoomHandler.info_packet(room)})
    else
      _invisible_or_gone -> :ok
    end
  end

  defp send_npc_vanish_packet_to(to_char_id, npc_entity_id) do
    case UnitRegistry.get_player_pid(to_char_id) do
      {:ok, to_pid} ->
        GenServer.cast(to_pid, {:send_packet, NpcPackets.vanish_packet(npc_entity_id)})

      {:error, :not_found} ->
        :ok
    end
  end

  defp send_shop_spawn_packet_to(to_char_id, %Shop{} = shop) do
    case UnitRegistry.get_player_pid(to_char_id) do
      {:ok, to_pid} ->
        shop_entity_id = Shop.Registry.entity_id(shop)

        packet = %UnitSpawn{
          object_type: ObjectType.npc(),
          aid: shop_entity_id,
          gid: shop_entity_id,
          speed: 0,
          body_state: 0,
          health_state: 0,
          effect_state: 0,
          job: shop.sprite,
          head: 0,
          weapon: 0,
          shield: 0,
          accessory: 0,
          accessory2: 0,
          accessory3: 0,
          head_palette: 0,
          body_palette: 0,
          head_dir: 0,
          robe: 0,
          guild_id: 0,
          sex: 0,
          x: shop.x,
          y: shop.y,
          dir: shop.dir,
          clevel: 0,
          max_hp: 0,
          hp: 0,
          is_boss: false,
          name: shop.name,
          moving: false
        }

        GenServer.cast(to_pid, {:send_packet, packet})

      {:error, :not_found} ->
        :ok
    end
  end

  defp send_shop_vanish_packet_to(to_char_id, shop_entity_id) do
    case UnitRegistry.get_player_pid(to_char_id) do
      {:ok, to_pid} ->
        vanish_packet = %UnitDespawn{
          gid: shop_entity_id,
          reason: DespawnReason.out_of_sight()
        }

        GenServer.cast(to_pid, {:send_packet, vanish_packet})

      {:error, :not_found} ->
        :ok
    end
  end

  defp send_item_spawn_packet_to(to_char_id, %GroundItem{} = item) do
    case UnitRegistry.get_player_pid(to_char_id) do
      {:ok, to_pid} ->
        packet = %ItemOnGround{
          ground_id: item.id,
          nameid: item.nameid,
          amount: item.amount,
          x: item.x,
          y: item.y,
          sub_x: item.sub_x,
          sub_y: item.sub_y,
          identified: item.identified,
          is_falling: false
        }

        GenServer.cast(to_pid, {:send_packet, packet})

      {:error, :not_found} ->
        :ok
    end
  end

  # NOTE: leaving view is neither a pickup nor an expiry, but the frozen proto
  # only offers PICKED_UP/EXPIRED; EXPIRED is the silent-removal visual that
  # matches "walked out of range". Add a dedicated reason if the client ever
  # needs to distinguish them.
  defp send_item_vanish_packet_to(to_char_id, ground_id) do
    case UnitRegistry.get_player_pid(to_char_id) do
      {:ok, to_pid} ->
        GenServer.cast(
          to_pid,
          {:send_packet, %ItemVanished{ground_id: ground_id, reason: :EXPIRED}}
        )

      {:error, :not_found} ->
        :ok
    end
  end
end
