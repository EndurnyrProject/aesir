defmodule Aesir.ZoneServer.Unit.Homunculus.Handlers.MovementHandler do
  @moduledoc """
  Executes Homunculus paths and separation recovery in the owner aggregate.
  """

  alias Aesir.Net.Knockback
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Mmo.Combat.CombatPermissions
  alias Aesir.ZoneServer.Mmo.Homunculus.Stats
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.Woe.Rules
  alias Aesir.ZoneServer.Pathfinding
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.ConfusedWalk
  alias Aesir.ZoneServer.Unit.HitStop
  alias Aesir.ZoneServer.Unit.Homunculus.Clock
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.CastingHandler
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Homunculus.NaturalRegen
  alias Aesir.ZoneServer.Unit.Homunculus.StateCommit
  alias Aesir.ZoneServer.Unit.Movement
  alias Aesir.ZoneServer.Unit.MovementEngine
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatusManager
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @separation_delay 3_000
  @adjacent_offsets [{0, -1}, {-1, 0}, {1, 0}, {0, 1}, {-1, -1}, {1, -1}, {-1, 1}, {1, 1}]

  @doc "Validates an explicit destination through the production pathfinder."
  @spec validate_destination(SessionState.t(), {integer(), integer()}) :: :ok | {:error, atom()}
  def validate_destination(%SessionState{} = session, destination) do
    case path(session, destination) do
      {:ok, _cells} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Starts an explicit path to one traversable cell on the current map."
  @spec move_to(SessionState.t(), {integer(), integer()}) :: SessionState.t()
  def move_to(%SessionState{} = session, destination) do
    session = CastingHandler.cancel(session)

    case request_path(session, destination) do
      {:ok, cells} -> start_path(session, cells, nil, false)
      {:error, _reason} -> stop(session, true)
    end
  end

  @doc """
  Rejects offensive knockback on current castle ground before displacement
  commit. A knockback a wall keeps on the Homunculus's own cell only stops its
  walk, keeping its target.
  """
  @spec knockback(
          SessionState.t(),
          pos_integer(),
          integer(),
          integer(),
          String.t(),
          integer(),
          integer()
        ) :: SessionState.t()
  def knockback(%SessionState{} = session, gid, expected_x, expected_y, map_name, x, y) do
    current_map = if session.homunculus, do: session.homunculus.map_name

    cond do
      is_binary(current_map) and Rules.ground?(current_map) ->
        session

      {x, y} == {expected_x, expected_y} ->
        stop_blown_in_place(session, gid, {x, y, map_name})

      true ->
        displace(session, gid, expected_x, expected_y, map_name, x, y)
    end
  end

  defp stop_blown_in_place(session, gid, expected) do
    with %HomunculusState{world_gid: ^gid, movement_state: :moving} = homunculus <-
           session.homunculus,
         true <- HomunculusState.living?(homunculus),
         true <- {homunculus.x, homunculus.y, homunculus.map_name} == expected do
      stop(session, false)
    else
      _other -> session
    end
  end

  @doc "Commits displacement only for the exact living Homunculus endpoint."
  @spec displace(
          SessionState.t(),
          pos_integer(),
          integer(),
          integer(),
          String.t(),
          integer(),
          integer()
        ) :: SessionState.t()
  def displace(%SessionState{} = session, gid, expected_x, expected_y, map_name, x, y) do
    with %HomunculusState{world_gid: ^gid} = homunculus <- session.homunculus,
         true <- HomunculusState.living?(homunculus),
         true <-
           {homunculus.x, homunculus.y, homunculus.map_name} ==
             {expected_x, expected_y, map_name},
         true <- Cell.traversable?(map_name, x, y) do
      commit_displacement(session, homunculus, gid, map_name, x, y)
    else
      _invalid -> session
    end
  end

  @doc """
  Turns the exact living Homunculus to `dir` where it stands. Anything else
  leaves the session unchanged.
  """
  @spec turn(SessionState.t(), pos_integer(), 0..7) :: SessionState.t()
  def turn(%SessionState{} = session, gid, dir) do
    with %HomunculusState{world_gid: ^gid} = homunculus <- session.homunculus,
         true <- HomunculusState.living?(homunculus) do
      StateCommit.commit(session, %{homunculus | dir: dir})
    else
      _invalid -> session
    end
  end

  @doc """
  Warps the exact living Homunculus endpoint to `(x, y)` on `map_name`: it
  stops, leaves the ground units of its old cell and appears on the new one
  (`StateCommit.commit_warp/2`). Anything else leaves the session unchanged.
  """
  @spec warp(
          SessionState.t(),
          pos_integer(),
          integer(),
          integer(),
          String.t(),
          integer(),
          integer()
        ) :: SessionState.t()
  def warp(%SessionState{} = session, gid, expected_x, expected_y, map_name, x, y) do
    with %HomunculusState{world_gid: ^gid} = homunculus <- session.homunculus,
         true <- HomunculusState.living?(homunculus),
         true <-
           {homunculus.x, homunculus.y, homunculus.map_name} ==
             {expected_x, expected_y, map_name},
         true <- Cell.traversable?(map_name, x, y) do
      session |> warp_to(x, y) |> sync_separation()
    else
      _invalid -> session
    end
  end

  @doc "Leaves standby and paths to a deterministic traversable cell beside the owner."
  @spec follow(SessionState.t()) :: SessionState.t()
  def follow(%SessionState{} = session) do
    case follow_result(session) do
      {:ok, updated} -> updated
      {:error, _reason, unchanged} -> stop(unchanged, true)
    end
  end

  @doc "Returns the observable outcome of following through the production pathfinder."
  @spec follow_result(SessionState.t()) ::
          {:ok, SessionState.t()} | {:error, atom(), SessionState.t()}
  def follow_result(%SessionState{} = session) do
    with destination when not is_nil(destination) <- owner_adjacent_cell(session),
         {:ok, cells} <- request_path(session, destination) do
      {:ok, session |> CastingHandler.cancel() |> start_path(cells, nil, false)}
    else
      nil -> {:error, :invalid_goal, session}
      {:error, reason} -> {:error, reason, session}
    end
  end

  @doc "Stops movement, casting, and targeting until another explicit action clears standby."
  @spec standby(SessionState.t()) :: SessionState.t()
  def standby(%SessionState{} = session) do
    session
    |> CastingHandler.cancel()
    |> stop(true)
    |> put_standby(true)
  end

  @doc """
  Paths toward a live typed target and stops within attack range. A target the
  owner's combat bans or the target master's attack immunity refuse is dropped
  before any path starts.
  """
  @spec chase(SessionState.t(), Unit.Ref.t()) :: SessionState.t()
  def chase(%SessionState{} = session, target_ref) do
    with %HomunculusState{} = homunculus <- session.homunculus,
         false <- attack_refused?(homunculus, target_ref),
         {:ok, {target_x, target_y, target_map}} <- target_position(target_ref),
         true <- target_map == homunculus.map_name,
         true <-
           distance({homunculus.x, homunculus.y}, {target_x, target_y}) > homunculus.attack_range,
         destination when not is_nil(destination) <-
           adjacent_to_target(homunculus, {target_x, target_y}),
         {:ok, cells} <- request_path(session, destination) do
      start_path(session, cells, target_ref, false)
    else
      false -> stop(session, false)
      _invalid -> stop(session, true)
    end
  end

  defp attack_refused?(%HomunculusState{owner_character_id: owner}, target_ref) do
    source = {:player, owner}

    CombatPermissions.blocked?(source, target_ref) or
      CombatPermissions.immune?(source, target_ref)
  end

  @doc "Consumes exactly one matching movement timer and advances at most one cell."
  @spec tick(reference(), SessionState.t()) :: SessionState.t()
  def tick(ref, %SessionState{} = session) do
    if session.homunculus_runtime.movement_timer_ref == ref do
      runtime = %{session.homunculus_runtime | movement_timer_ref: nil}
      session = %{session | homunculus_runtime: runtime}
      tick_current(session)
    else
      session
    end
  end

  @doc """
  Starts the walk a walk delay held back, unless the Homunculus died, casts or
  has no path left to its destination.
  """
  @spec walk_delay_over(reference(), SessionState.t()) :: SessionState.t()
  def walk_delay_over(ref, %SessionState{} = session) do
    runtime = session.homunculus_runtime

    if runtime.walk_delay_timer_ref == ref do
      cleared = %{runtime | walk_delay_timer_ref: nil, delayed_destination: nil}
      start_delayed_path(%{session | homunculus_runtime: cleared}, runtime.delayed_destination)
    else
      session
    end
  end

  defp start_delayed_path(session, destination) do
    with %HomunculusState{action_state: :idle} = homunculus <- session.homunculus,
         {:ok, cells} <- path(session, destination) do
      start_path(session, cells, homunculus.target, homunculus.standby?)
    else
      _held -> session
    end
  end

  @doc """
  Gives the exact living Homunculus a skill's walk delay of `duration` ms: it
  may not walk until the delay ends, and a walk in progress stops as a hit
  stop does. A delay already running past `duration` is kept and stops nothing.
  """
  @spec walk_delay(SessionState.t(), pos_integer(), pos_integer()) :: SessionState.t()
  def walk_delay(%SessionState{} = session, gid, duration) do
    now = HitStop.now()

    with %HomunculusState{world_gid: ^gid} = homunculus <- session.homunculus,
         true <- HomunculusState.living?(homunculus),
         false <- HomunculusState.walk_delayed?(homunculus, now + duration) do
      delayed = HomunculusState.apply_walk_delay(homunculus, duration, now)
      session |> StateCommit.commit(delayed) |> hit_stop()
    else
      _unchanged -> session
    end
  end

  @doc "Arms or cancels the singleton separation timer from current owner distance."
  @spec sync_separation(SessionState.t()) :: SessionState.t()
  def sync_separation(%SessionState{} = session) do
    if separated?(session) do
      arm_separation(session)
    else
      cancel_separation(session)
    end
  end

  @doc "Revalidates a matching separation timeout before deterministic relocation."
  @spec separation_timeout(reference(), SessionState.t()) :: SessionState.t()
  def separation_timeout(ref, %SessionState{} = session) do
    if session.homunculus_runtime.separation_timer_ref == ref do
      runtime = %{session.homunculus_runtime | separation_timer_ref: nil}
      session = %{session | homunculus_runtime: runtime}
      if separated?(session), do: relocate(session), else: session
    else
      session
    end
  end

  @doc """
  Stops a walking Homunculus that a damaging hit stopped (`HitStop`): it
  finishes the step it is taking when at most half of it is left, else it stays
  on its cell, keeping its target. The caller has already ruled out endure.
  """
  @spec hit_stop(SessionState.t()) :: SessionState.t()
  def hit_stop(
        %SessionState{
          homunculus_runtime: %{
            movement_timer_ref: ref,
            movement_path: [next | _rest],
            movement_step: {due_at, duration}
          }
        } = session
      )
      when is_reference(ref) do
    homunculus = session.homunculus

    with %HomunculusState{} <- homunculus,
         :finish_step <- HitStop.plan({due_at, duration, ref}, HitStop.now()),
         true <- Cell.traversable?(homunculus.map_name, elem(next, 0), elem(next, 1)) do
      runtime = Clock.cancel_field(session.homunculus_runtime, :movement_timer_ref)

      %{session | homunculus_runtime: %{runtime | movement_path: [next]}}
      |> take_step()
      |> sync_separation()
    else
      _stay -> stop(session, false)
    end
  end

  def hit_stop(%SessionState{} = session), do: session

  @doc """
  Halts the exact living Homunculus endpoint where it stands (a status's forced
  stop), keeping its target. A walking one stops on its cell; a standing one
  keeps what it is doing and is queued for the observers' next snapshot, so
  its position is fixed for them too. Anything else leaves the session
  unchanged.
  """
  @spec force_stop(SessionState.t(), pos_integer()) :: SessionState.t()
  def force_stop(%SessionState{} = session, gid) do
    with %HomunculusState{world_gid: ^gid} = homunculus <- session.homunculus,
         true <- HomunculusState.living?(homunculus) do
      fix_position(session, homunculus)
    else
      _other -> session
    end
  end

  defp fix_position(session, %HomunculusState{movement_state: :moving}), do: stop(session, false)

  defp fix_position(session, %HomunculusState{} = homunculus) do
    Movement.mark_dirty(homunculus.map_name, :homunculus, homunculus.world_gid, 0)
    session
  end

  @doc "Cancels all movement-owned timers and path bookkeeping."
  @spec cancel(SessionState.t()) :: SessionState.t()
  def cancel(%SessionState{} = session) do
    runtime =
      session.homunculus_runtime
      |> Clock.cancel_field(:movement_timer_ref)
      |> Clock.cancel_field(:separation_timer_ref)
      |> clear_path()

    %{session | homunculus_runtime: runtime}
  end

  defp tick_current(%SessionState{} = session) do
    if match?(%HomunculusState{}, session.homunculus) and
         HomunculusState.living?(session.homunculus) do
      session
      |> refresh_chase()
      |> take_step()
      |> apply_redirect()
      |> sync_separation()
    else
      stop(session, true)
    end
  end

  defp refresh_chase(%SessionState{} = session) do
    target = session.homunculus.target

    if is_tuple(target), do: refresh_typed_chase(session, target), else: session
  end

  defp refresh_typed_chase(session, target) do
    case target_position(target) do
      {:ok, {x, y, map}} when map == session.homunculus.map_name ->
        if distance({session.homunculus.x, session.homunculus.y}, {x, y}) <=
             session.homunculus.attack_range,
           do: stop(session, false),
           else: session

      _missing ->
        stop(session, true)
    end
  end

  defp take_step(%SessionState{homunculus_runtime: %{movement_path: []}} = session),
    do: stop(session, false)

  defp take_step(%SessionState{} = session) do
    [{next_x, next_y} | rest] = session.homunculus_runtime.movement_path
    homunculus = session.homunculus

    if Cell.traversable?(homunculus.map_name, next_x, next_y) do
      runtime = %{session.homunculus_runtime | movement_path: rest}
      moving? = rest != []

      updated = %{
        homunculus
        | x: next_x,
          y: next_y,
          dir: Geometry.calculate_direction(homunculus.x, homunculus.y, next_x, next_y),
          action_state: if(moving?, do: :moving, else: :idle),
          movement_state: if(moving?, do: :moving, else: :standing)
      }

      session = session |> Map.put(:homunculus_runtime, runtime) |> StateCommit.commit(updated)
      if moving?, do: arm_movement(session), else: session
    else
      repath_once(session)
    end
  end

  defp repath_once(%SessionState{homunculus_runtime: %{movement_path: path}} = session) do
    case List.last(path) do
      nil ->
        stop(session, false)

      destination ->
        case path(session, destination) do
          {:ok, []} -> stop(session, false)
          {:ok, cells} -> start_path(session, cells, session.homunculus.target, false)
          {:error, _reason} -> stop(session, true)
        end
    end
  end

  defp apply_redirect(%SessionState{homunculus_runtime: %{movement_redirect: nil}} = session),
    do: session

  defp apply_redirect(session) do
    destination = session.homunculus_runtime.movement_redirect
    session = cancel_movement(session)
    homunculus = session.homunculus

    with {:ok, map} <- MapCache.get(homunculus.map_name),
         {:ok, cells} <- Pathfinding.rewalk_path(map, {homunculus.x, homunculus.y}, destination) do
      start_path(session, cells, homunculus.target, homunculus.standby?)
    else
      _blocked -> stop(session, true)
    end
  end

  defp start_path(
         %SessionState{homunculus_runtime: %{movement_timer_ref: ref}} = session,
         cells,
         target,
         standby?
       )
       when is_reference(ref) do
    homunculus = session.homunculus
    destination = List.last(cells) || {homunculus.x, homunculus.y}
    runtime = %{session.homunculus_runtime | movement_redirect: destination}

    session
    |> Map.put(:homunculus_runtime, runtime)
    |> StateCommit.commit(%{homunculus | target: target, standby?: standby?})
  end

  defp start_path(session, [], target, standby?) do
    session
    |> stop(is_nil(target))
    |> put_target(target)
    |> put_standby(standby?)
  end

  defp start_path(session, cells, target, standby?) do
    if HomunculusState.walk_delayed?(session.homunculus, HitStop.now()),
      do: delay_path(session, List.last(cells), target, standby?),
      else: walk_path(session, cells, target, standby?)
  end

  # A walk asked for during a walk delay starts one millisecond after it ends.
  defp delay_path(session, destination, target, standby?) do
    session = session |> stop(false) |> put_target(target) |> put_standby(standby?)
    wait = session.homunculus.walk_delay_until + 1 - HitStop.now()
    ref = Clock.arm(max(wait, 0), :walk_delay_over)

    runtime = %{
      session.homunculus_runtime
      | walk_delay_timer_ref: ref,
        delayed_destination: destination
    }

    %{session | homunculus_runtime: runtime}
  end

  defp walk_path(session, cells, target, standby?) do
    session = cancel_movement(session)

    runtime =
      session.homunculus_runtime
      |> Map.put(:movement_path, cells)
      |> NaturalRegen.reset()

    homunculus = %{
      session.homunculus
      | action_state: :moving,
        movement_state: :moving,
        target: target,
        standby?: standby?
    }

    session
    |> Map.put(:homunculus_runtime, runtime)
    |> StateCommit.commit(homunculus)
    |> arm_movement()
  end

  defp stop(session, clear_target?) do
    session = cancel_movement(session)

    case session.homunculus do
      %HomunculusState{} = homunculus ->
        target = if clear_target?, do: nil, else: homunculus.target

        StateCommit.commit(session, %{
          homunculus
          | action_state: :idle,
            movement_state: :standing,
            target: target
        })

      nil ->
        session
    end
  end

  defp put_target(%SessionState{} = session, target) do
    case session.homunculus do
      %HomunculusState{} = homunculus ->
        StateCommit.commit(session, %{homunculus | target: target})

      nil ->
        session
    end
  end

  defp put_standby(%SessionState{} = session, value) do
    case session.homunculus do
      %HomunculusState{} = homunculus ->
        StateCommit.commit(session, %{homunculus | standby?: value})

      nil ->
        session
    end
  end

  defp commit_displacement(session, homunculus, gid, map_name, x, y) do
    session = cancel_movement(session)

    updated = %{
      homunculus
      | x: x,
        y: y,
        action_state: stopped_action(homunculus.action_state),
        movement_state: :standing
    }

    committed = session |> StateCommit.commit(updated) |> sync_separation()
    packet = %Knockback{unit_id: gid, dst_x: x, dst_y: y}
    Broadcast.to_in_range(map_name, x, y, Config.view_range(), packet)
    committed
  end

  defp cancel_movement(session) do
    runtime =
      session.homunculus_runtime |> Clock.cancel_field(:movement_timer_ref) |> clear_path()

    %{session | homunculus_runtime: runtime}
  end

  defp clear_path(runtime) do
    runtime = Clock.cancel_field(runtime, :walk_delay_timer_ref)
    %{runtime | movement_path: [], movement_redirect: nil, delayed_destination: nil}
  end

  defp stopped_action(:moving), do: :idle
  defp stopped_action(action), do: action

  defp arm_movement(session) do
    homunculus = session.homunculus
    modifiers = ModifierCalculator.get_all_modifiers(:homunculus, homunculus.world_gid)
    owner_speed = StatusManager.current_walk_speed(session.game_state)
    speed = Stats.walk_speed(homunculus, modifiers, owner_speed)
    [next | _rest] = session.homunculus_runtime.movement_path
    interval = MovementEngine.step_delay(speed, {homunculus.x, homunculus.y}, next)
    ref = Clock.arm(interval, :movement_tick)

    runtime = %{
      session.homunculus_runtime
      | movement_timer_ref: ref,
        movement_step: {HitStop.now() + interval, interval}
    }

    %{session | homunculus_runtime: runtime}
  end

  defp arm_separation(%SessionState{homunculus_runtime: %{separation_timer_ref: ref}} = session)
       when is_reference(ref),
       do: session

  defp arm_separation(session) do
    ref = Clock.arm(@separation_delay, :separation_timeout)
    %{session | homunculus_runtime: %{session.homunculus_runtime | separation_timer_ref: ref}}
  end

  defp cancel_separation(session) do
    %{
      session
      | homunculus_runtime: Clock.cancel_field(session.homunculus_runtime, :separation_timer_ref)
    }
  end

  @doc "Warps to the first deterministic traversable owner-adjacent cell."
  @spec relocate(SessionState.t()) :: SessionState.t()
  def relocate(%SessionState{} = session) do
    case owner_adjacent_cell(session) do
      nil ->
        session

      {x, y} ->
        warp_to(session, x, y)
    end
  end

  @doc """
  Removes the active Homunculus from its map and puts it back on `(x, y)`: its
  cast is cancelled, its walk and attack stop and its attack delay ends, it
  loses the statuses a unit leaving its map loses, and it is committed as a
  warp (`StateCommit.commit_warp/2`), the same cell included.
  """
  @spec warp_to(SessionState.t(), integer(), integer()) :: SessionState.t()
  def warp_to(%SessionState{} = session, x, y) do
    %HomunculusState{world_gid: gid} = session.homunculus
    true = is_integer(gid)
    session = session |> CastingHandler.interrupt() |> cancel_movement()
    runtime = %{session.homunculus_runtime | last_basic_attack_at_ms: nil}
    StatusInterpreter.remove_on_map_change(:homunculus, gid)

    homunculus = %{
      session.homunculus
      | x: x,
        y: y,
        action_state: :idle,
        movement_state: :standing,
        target: nil
    }

    session = %{session | homunculus_runtime: runtime}
    StateCommit.commit_warp(session, HomunculusState.release_skills(homunculus))
  end

  defp path(%SessionState{} = session, {x, y}) when is_integer(x) and is_integer(y) do
    homunculus = session.homunculus

    with true <- match?(%HomunculusState{}, homunculus),
         true <- HomunculusState.living?(homunculus),
         {:ok, map} <- MapCache.get(homunculus.map_name),
         true <- x >= 0 and y >= 0 and x < map.xs and y < map.ys,
         true <- Cell.traversable?(homunculus.map_name, x, y),
         {:ok, cells} <- Pathfinding.walk_path(map, {homunculus.x, homunculus.y}, {x, y}) do
      {:ok, cells}
    else
      false -> {:error, :invalid_destination}
      {:error, reason} -> {:error, reason}
    end
  end

  defp path(_session, _destination), do: {:error, :invalid_destination}

  # A walk request whose destination has a path walks it, or while the
  # Homunculus is confused the path to its random cell (`ConfusedWalk`).
  defp request_path(session, destination) do
    with {:ok, cells} <- path(session, destination) do
      homunculus = session.homunculus
      from = {homunculus.x, homunculus.y}

      case ConfusedWalk.destination(
             :homunculus,
             homunculus.world_gid,
             homunculus.map_name,
             from,
             destination
           ) do
        ^destination -> {:ok, cells}
        random -> path(session, random)
      end
    end
  end

  defp target_position({type, id}) do
    with {:ok, {_module, state, _pid}} <- UnitRegistry.get_unit(type, id),
         true <- Unit.living?(state),
         {:ok, {x, y, map}} <- SpatialIndex.get_unit_position(type, id) do
      {:ok, {x, y, map}}
    else
      _invalid -> {:error, :target_unavailable}
    end
  end

  defp adjacent_to_target(homunculus, target) do
    @adjacent_offsets
    |> Enum.map(fn {dx, dy} -> {elem(target, 0) + dx, elem(target, 1) + dy} end)
    |> Enum.filter(fn {x, y} -> Cell.traversable?(homunculus.map_name, x, y) end)
    |> Enum.min_by(&distance({homunculus.x, homunculus.y}, &1), fn -> nil end)
  end

  defp owner_adjacent_cell(%SessionState{} = session) do
    owner = session.game_state
    homunculus = session.homunculus

    if match?(%HomunculusState{}, homunculus) and HomunculusState.living?(homunculus) and
         owner.map_name == homunculus.map_name do
      Enum.find_value(@adjacent_offsets, &traversable_owner_adjacent(owner, &1))
    end
  end

  defp traversable_owner_adjacent(owner, {dx, dy}) do
    cell = {owner.x + dx, owner.y + dy}
    if Cell.traversable?(owner.map_name, elem(cell, 0), elem(cell, 1)), do: cell
  end

  defp separated?(%SessionState{} = session) do
    owner = session.game_state
    homunculus = session.homunculus

    match?(%HomunculusState{}, homunculus) and HomunculusState.living?(homunculus) and
      owner.map_name == homunculus.map_name and
      distance({owner.x, owner.y}, {homunculus.x, homunculus.y}) > Config.view_range()
  end

  defp distance({x1, y1}, {x2, y2}), do: max(abs(x1 - x2), abs(y1 - y2))
end
