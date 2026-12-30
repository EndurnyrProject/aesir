defmodule Aesir.ZoneServer.Unit.Player.Handlers.CombatActionHandler do
  @moduledoc """
  Handles combat-related actions for players, including move-to-attack behavior.

  This module coordinates between the combat system and movement system to enable
  players to automatically move within range when attempting to attack distant targets.
  """

  require Logger

  alias Aesir.Commons.GameMode
  alias Aesir.Net.MoveStop
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.AttackPositioning
  alias Aesir.ZoneServer.Mmo.Combat.AttackSpeed
  alias Aesir.ZoneServer.Mmo.Combat.CombatPermissions
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit.Landing
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonRunning, as: Running
  alias Aesir.ZoneServer.Mmo.Skills.Monk.Combo
  alias Aesir.ZoneServer.Mmo.Skills.Sage.SaFreecast
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.WeaponTypes
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Pathfinding
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Inventory
  alias Aesir.ZoneServer.Unit.Inventory.Ammo
  alias Aesir.ZoneServer.Unit.Player.ActionBlocks
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatusManager
  alias Aesir.ZoneServer.Unit.Player.Handoff
  alias Aesir.ZoneServer.Unit.Player.InventoryView
  alias Aesir.ZoneServer.Unit.Player.Logout
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.SessionTimers
  alias Aesir.ZoneServer.Unit.Player.StateCommit
  alias Aesir.ZoneServer.Unit.Player.Stats

  @doc """
  Handles an attack request, initiating move-to-range if necessary.

  ## Parameters
    - state: The player session state
    - target_id: ID of the target to attack
    - action_type: Attack action type (0 = single, 7 = continuous)

  ## Returns
    - {:noreply, updated_state} with appropriate action state set
  """
  @spec handle_attack_request(map(), integer(), integer()) :: {:noreply, map()}
  def handle_attack_request(state, target_id, action_type) do
    # An attack request ends any skill use remembered during a walk. It keeps an
    # open combo window: only another skill attack ends one.
    state = Map.put(state, :step_action, nil)

    if can_attack?(state.game_state) do
      do_handle_attack_request(state, target_id, action_type)
    else
      {:noreply, end_attack(state)}
    end
  end

  defp can_attack?(game_state) do
    not ActionBlocks.blocked?(game_state, :attack) and
      Interpreter.can_attack?(:player, game_state.character_id)
  end

  @doc """
  Ends the player's attack: the target and its pending swing are dropped, a
  chase goes on as a plain walk or ends where the player stands, an attacking
  player goes idle, and a cast in flight keeps running.
  """
  @spec end_attack(SessionState.t()) :: SessionState.t()
  def end_attack(%{game_state: %{action_state: :combat_moving} = game_state} = state) do
    next_action = if game_state.movement_state == :moving, do: :moving, else: :idle

    {:ok, disengaged} =
      game_state |> PlayerState.clear_combat_intent() |> PlayerState.transition_to(next_action)

    StateCommit.commit(state, disengaged)
  end

  def end_attack(state) do
    {:noreply, stopped} = handle_stop_attack(state)
    stopped
  end

  defp do_handle_attack_request(state, target_id, action_type) do
    Logger.debug(
      "Attack request: player #{state.game_state.character_id} -> target #{target_id} (action #{action_type})"
    )

    case acquire_target(state.game_state, target_id) do
      {:error, :invalid_target} ->
        refuse_attack_order(state)

      {:error, reason} when reason in [:different_map, :out_of_view] ->
        Logger.debug(
          "Attack rejected: target #{target_id} not acquirable for player #{state.game_state.character_id} (#{inspect(reason)})"
        )

        {:noreply, state}

      resolution ->
        acquire_and_attack(state, target_id, action_type, resolution)
    end
  end

  # Server-authoritative target acquisition: the client may only attack a unit it
  # could legitimately see. A unit is acquirable only when it is on the same map
  # and within view range (the square the coordinator uses to decide
  # what entities a client is told about). This rejects cross-map attacks and
  # attacks on units the client never received, and stops the move-to-attack
  # logic from auto-walking the player toward an unseen target. A visible
  # target the player may not attack refuses the order before the attack delay
  # is consulted, so a refused retarget also drops the current attack.
  # A target missing from the index passes through as its resolution error.
  defp acquire_target(game_state, target_id) do
    with {:ok, type, {x, y, map}} <- Combat.resolve_target_position(target_id),
         :ok <- ensure_in_view(game_state, map, x, y) do
      permit_target(game_state, {type, target_id}, {x, y})
    end
  end

  defp ensure_in_view(%{map_name: map_name}, map, _x, _y) when map != map_name,
    do: {:error, :different_map}

  defp ensure_in_view(game_state, _map, x, y) do
    if Geometry.chebyshev_distance(game_state.x, game_state.y, x, y) > Config.view_range(),
      do: {:error, :out_of_view},
      else: :ok
  end

  defp acquire_and_attack(state, target_id, action_type, resolution) do
    # Store the action type in game state for later use
    state = %{state | game_state: %{state.game_state | combat_action_type: action_type}}

    # Only the attack delay and a combo window's hold gate a requested attack:
    # the after-cast skill delay never does. A request inside them takes the
    # target now and swings, or walks, once they end.
    attack_delay = compute_attack_delay(state.game_state)

    wait =
      PlayerState.attack_wait(state.game_state, attack_delay, AttackSpeed.current_timestamp())

    if wait == 0 do
      case range_to(state.game_state, resolution) do
        {:in_range, _distance} ->
          execute_immediate_attack(state, target_id)

        {:out_of_range, target_pos} ->
          approach_target(state, target_id, action_type, target_pos)

        {:error, reason} ->
          Logger.warning("Attack range check failed: #{inspect(reason)}")
          {:noreply, state}
      end
    else
      timer_ref = schedule_attack(target_id, wait)

      game_state =
        %{state.game_state | combat_target_id: target_id}
        |> PlayerState.set_continuous_timer(timer_ref)

      {:noreply, StateCommit.commit(state, game_state)}
    end
  end

  defp refuse_attack_order(%{game_state: %{action_state: :combat_moving}} = state),
    do: {:noreply, cancel_combat_intent(state)}

  defp refuse_attack_order(state), do: handle_stop_attack(state)

  @doc """
  Handles reaching the attack position after combat movement. The attack only
  resumes if the player is still allowed to attack.
  """
  @spec handle_reached_attack_position(map()) :: {:noreply, map()}
  def handle_reached_attack_position(%{game_state: %{combat_target_id: nil}} = state) do
    Logger.warning("Reached attack position but no combat_target_id set")
    {:noreply, state}
  end

  def handle_reached_attack_position(%{game_state: game_state} = state) do
    if can_attack?(game_state) do
      case check_attack_range(state, game_state.combat_target_id) do
        {:in_range, _distance} ->
          execute_immediate_attack(state, game_state.combat_target_id)

        {:out_of_range, target_pos} ->
          Logger.debug("Target moved out of range to #{inspect(target_pos)}, recalculating path")

          initiate_combat_movement(
            state,
            game_state.combat_target_id,
            game_state.combat_action_type,
            target_pos
          )

        {:error, reason} ->
          Logger.debug("Target no longer available: #{reason}")
          {:noreply, cancel_combat_intent(state)}
      end
    else
      {:noreply, end_attack(state)}
    end
  end

  @doc """
  Drives one iteration of the server-authoritative continuous auto-attack loop,
  fired by the `{:combat, {:auto_attack, target_id}}` timer.

  Only proceeds while the target is still the locked one and the player may
  attack (no attack block or disabling status). In range it swings and re-arms the
  next timer; out of range it re-approaches (the loop resumes from
  `handle_reached_attack_position/1`); otherwise it disengages.
  """
  @spec handle_auto_attack(map(), integer()) :: {:noreply, map()}
  def handle_auto_attack(%{game_state: game_state} = state, target_id) do
    cond do
      game_state.combat_target_id != target_id ->
        {:noreply, state}

      # A swing falling inside a cast ends the attack and leaves the cast running
      game_state.casting != nil and not SaFreecast.known?(game_state) ->
        {:noreply, StateCommit.commit(state, PlayerState.stop_attack(game_state))}

      not can_attack?(game_state) ->
        {:noreply, end_attack(state)}

      true ->
        continue_auto_attack(state, target_id)
    end
  end

  defp continue_auto_attack(state, target_id) do
    case check_attack_range(state, target_id) do
      {:in_range, _distance} ->
        swing_or_wait(state, target_id)

      {:out_of_range, target_pos} ->
        initiate_combat_movement(
          state,
          target_id,
          state.game_state.combat_action_type,
          target_pos
        )

      {:error, _reason} ->
        {:noreply, end_attack(state)}
    end
  end

  defp schedule_attack(target_id, delay),
    do: SessionTimers.send_after({:combat, {:auto_attack, target_id}}, delay)

  # Honour the ASPD gate on the loop the same way `acquire_and_attack/3` does: a
  # duplicate or early auto-attack tick must not swing before the cooldown
  # elapses. When it is too soon, re-arm for the remaining delay instead. Waiting
  # on a target in range is an attack step and opens the logout window.
  defp swing_or_wait(%{game_state: game_state} = state, target_id) do
    attack_delay = compute_attack_delay(game_state)

    case PlayerState.attack_wait(game_state, attack_delay, AttackSpeed.current_timestamp()) do
      0 ->
        execute_immediate_attack(state, target_id)

      remaining ->
        timer_ref = schedule_attack(target_id, remaining)

        {:noreply,
         state
         |> StateCommit.commit(PlayerState.set_continuous_timer(game_state, timer_ref))
         |> Logout.stamp()}
    end
  end

  @doc """
  Stops the player's attack because a stop-attacking status started: the
  attack target and any pending swing (including one a cast's attack lock
  resumed) are dropped, and an attacking player goes idle. A chase toward a
  target to attack, and any walk toward a skill or item, are left alone.
  """
  @spec handle_stop_attack(map()) :: {:noreply, map()}
  def handle_stop_attack(%{game_state: %{action_state: :combat_moving}} = state),
    do: {:noreply, state}

  def handle_stop_attack(%{game_state: game_state} = state) do
    stopped = PlayerState.stop_attack(game_state)

    stopped =
      if stopped.action_state == :attacking,
        do: elem(PlayerState.transition_to(stopped, :idle), 1),
        else: stopped

    {:noreply, StateCommit.commit(state, stopped)}
  end

  @doc """
  Cancels any active combat intent and transitions to idle.
  """
  @spec cancel_combat_intent(map()) :: map()
  def cancel_combat_intent(%{game_state: game_state} = state) do
    updated_game_state = PlayerState.clear_combat_intent(game_state)
    {:ok, transitioned_state} = PlayerState.transition_to(updated_game_state, :idle)
    StateCommit.commit(state, transitioned_state)
  end

  @doc """
  Calculates the optimal position to attack from, considering weapon range.
  """
  @spec get_optimal_attack_position({integer(), integer()}, {integer(), integer()}, integer()) ::
          {integer(), integer()}
  def get_optimal_attack_position({attacker_x, attacker_y}, {target_x, target_y}, weapon_range) do
    distance = Geometry.chebyshev_distance(attacker_x, attacker_y, target_x, target_y)

    if distance <= weapon_range do
      # Already in range
      {attacker_x, attacker_y}
    else
      # Calculate a position that's within weapon range of the target
      # We want to move to a position that's at most weapon_range cells from target

      # Calculate direction vector
      dx = target_x - attacker_x
      dy = target_y - attacker_y

      # For Chebyshev distance, we need to handle each axis independently
      # The optimal position should be at most weapon_range cells from target

      # Calculate how much we need to move
      max_component = max(abs(dx), abs(dy))

      if max_component > 0 do
        # We need to be (max_component - weapon_range) cells closer
        cells_to_move = max_component - weapon_range
        scale = cells_to_move / max_component

        # Move towards target by the calculated amount
        optimal_x = attacker_x + round(dx * scale)
        optimal_y = attacker_y + round(dy * scale)
        {optimal_x, optimal_y}
      else
        {attacker_x, attacker_y}
      end
    end
  end

  # Private functions

  defp check_attack_range(state, target_id),
    do: range_to(state.game_state, get_target_position(state.game_state, target_id))

  defp range_to(game_state, {:ok, {target_x, target_y} = target_pos}) do
    distance = Geometry.chebyshev_distance(game_state.x, game_state.y, target_x, target_y)

    if distance <= Stats.attack_range(game_state.stats),
      do: {:in_range, distance},
      else: {:out_of_range, target_pos}
  end

  defp range_to(_game_state, {:error, _reason} = error), do: error

  defp get_target_position(game_state, target_id) do
    with {:ok, type, {x, y, _map}} <- Combat.resolve_target_position(target_id) do
      permit_target(game_state, {type, target_id}, {x, y})
    end
  end

  defp permit_target(game_state, {type, id} = target, position) do
    source = {:player, game_state.character_id}

    if CombatPermissions.blocked?(source, target) or CombatPermissions.immune?(source, target) or
         not Interpreter.targetable?(type, id),
       do: {:error, :invalid_target},
       else: {:ok, position}
  end

  defp execute_immediate_attack(state, target_id) do
    prev_action_state = state.game_state.action_state

    if prev_action_state == :casting and not SaFreecast.known?(state.game_state) do
      # A cast in flight blocks attacking unless the caster knows Free Cast, which
      # keeps the cast as an overlay and lets the swing run alongside it. A
      # standing caster reaches here in `:casting`; a moving-overlay caster is
      # already in `:moving`, whose edge to `:attacking` is always open.
      {:noreply, state}
    else
      do_execute_immediate_attack(state, target_id, prev_action_state)
    end
  end

  defp do_execute_immediate_attack(state, target_id, prev_action_state) do
    case PlayerState.transition_to(state.game_state, :attacking) do
      {:ok, transitioned_state} ->
        transitioned_state = anchor_swing_position(state, prev_action_state, transitioned_state)
        handle_attack_execution(state, target_id, transitioned_state)

      {:error, :invalid_transition} ->
        Logger.warning(
          "Cannot transition to attacking state from #{state.game_state.action_state} (current state)"
        )

        {:noreply, state}
    end
  end

  # Clients root a unit's sprite in place the moment its swing animation starts,
  # trusting the server position. The server steps into cells at the start of
  # each walk interval, so a swing that begins right after an approach (or that
  # cuts a walk short) lands while clients are still interpolating the walk,
  # stranding the sprite cells away from the target. Anchor the swing instead:
  # halt any in-flight walk and send the authoritative cell to the attacker and
  # nearby viewers. Steady auto-attack swings start from :attacking while
  # standing and stay silent. A run the halt ends is reconciled first, so the
  # swing uses the Spurt it may grant.
  defp anchor_swing_position(state, prev_action_state, game_state) do
    if game_state.movement_state == :moving or prev_action_state == :combat_moving do
      {ended, events} = MovementHandler.end_run(game_state)
      stopped = StateCommit.commit(state, PlayerState.stop_walking(ended))
      halted = StatusManager.refresh_events(stopped, events).game_state
      packet = %MoveStop{gid: halted.character_id, x: halted.x, y: halted.y}
      MessageRouter.send_to(state.connection_pid, packet)

      Broadcast.to_in_range(
        halted.map_name,
        halted.x,
        halted.y,
        halted.view_range,
        packet,
        exclude_id: halted.character_id
      )

      halted
    else
      game_state
    end
  end

  defp handle_attack_execution(state, target_id, transitioned_state) do
    weapon_type = Stats.weapon_type(transitioned_state.stats.equipment)

    allowed = WeaponTypes.ammo_subtypes_for(weapon_type, GameMode.mode())

    if WeaponTypes.requires_ammo?(weapon_type) and
         Ammo.check(transitioned_state.inventory, allowed, 1) != :ok do
      reason = ammo_failure(weapon_type)
      SkillHandler.report_cast_failure(0, transitioned_state.character_id, reason)
      handle_attack_failure(state, transitioned_state, reason)
    else
      do_execute_attack(state, target_id, transitioned_state, weapon_type)
    end
  end

  # A bow without usable arrows reports the missing ammunition; a gun reports
  # the bullet shortfall, whether the slot is empty or holds the wrong subtype.
  defp ammo_failure(:bow), do: :no_ammo
  defp ammo_failure(_gun), do: :need_more_bullet

  defp do_execute_attack(state, target_id, transitioned_state, weapon_type) do
    recalculate = fn game_state ->
      StatusManager.recalculate_after_status_change(%{state | game_state: game_state}).game_state
    end

    swing_time = AttackSpeed.current_timestamp()

    {result, transitioned_state} =
      Combat.execute_attack(
        transitioned_state.stats,
        transitioned_state,
        target_id,
        {:launch, recalculate}
      )

    case result do
      {:suspended, holder, token, continue} ->
        finish = &finish_parked_attack(&1, continue, target_id, weapon_type, swing_time)
        state = state |> StateCommit.commit(transitioned_state) |> Logout.stamp()
        park_swing(state, holder, token, finish)

      %Landing{} = landing ->
        :ok = DelayedHit.track(landing)
        handle_successful_attack(state, target_id, transitioned_state, weapon_type, nil)

      :ok ->
        handle_successful_attack(state, target_id, transitioned_state, weapon_type, nil)

      {:ok, {:combo, stage, duration}} ->
        handle_successful_attack(
          state,
          target_id,
          transitioned_state,
          weapon_type,
          {stage, duration}
        )

      {:ok, {:act_delay, delay}} ->
        handle_successful_attack(
          state,
          target_id,
          transitioned_state,
          weapon_type,
          {:act_delay, delay}
        )

      :intercepted ->
        handle_intercepted_attack(state, target_id, transitioned_state)

      {:error, :target_out_of_range} ->
        handle_target_out_of_range(state, target_id, transitioned_state)

      {:error, reason} ->
        handle_attack_failure(state, transitioned_state, reason)
    end
  end

  defp finish_parked_attack(current, continue, target_id, weapon_type, swing_time) do
    case continue.(current.game_state) do
      {%Landing{at: at} = landing, updated} ->
        :ok = DelayedHit.track(landing)

        result =
          handle_successful_attack(current, target_id, updated, weapon_type, nil, swing_time)

        {:landing, at, result}

      {:ok, updated} ->
        handle_successful_attack(current, target_id, updated, weapon_type, nil, swing_time)

      {{:suspended, holder, token, next}, _updated} ->
        finish = &finish_parked_attack(&1, next, target_id, weapon_type, swing_time)
        {:await, holder, token, finish}

      {{:error, reason}, updated} ->
        handle_attack_failure(current, updated, reason)
    end
  end

  @doc """
  Records a landing of the player's or its Homunculus's hit that another process
  scheduled. One passed on from the node the player left is due at the same
  moment in time here; when that node's clock cannot be read, it waits its whole
  delay again. Its target is on no map of this node, so it lands nothing, but it
  holds the player's recalculation until it is due, as any other.
  """
  @spec handle_schedule_hit(Landing.t(), SessionState.t()) :: {:noreply, SessionState.t()}
  def handle_schedule_hit(%Landing{at: at, impact: impact} = landing, state) do
    due =
      case Handoff.Time.local({at, node(impact.target_pid)}) do
        {:ok, due} -> due
        {:error, _reason} -> System.monotonic_time(:millisecond) + at - impact.started_at
      end

    :ok = DelayedHit.track(%{landing | at: due})
    {:noreply, state}
  end

  @doc """
  Lands the hits due at `at` whose targets are still eligible, then releases
  a held recalculation once no landing of the player is pending, always as a full
  one whatever held it.
  """
  @spec land_hits(SessionState.t(), integer()) :: {:noreply, SessionState.t()}
  def land_hits(%SessionState{} = state, at) do
    # The owner's Homunculus lands its own hits here too; they never hold the
    # owner's recalculation.
    # The player's landed state commits against the session before its
    # landings, so the commit sees what they changed.
    landed = DelayedHit.land_due(at, state)
    {:noreply, commit_impact(%{landed | game_state: state.game_state}, landed.game_state)}
  end

  defp commit_impact(state, player) do
    if player.stats.recalc_held and not DelayedHit.pending?({:player, player.character_id}) do
      StatusManager.recalculate_from(
        state,
        %{player | stats: Stats.force_full_recalculation(player.stats)}
      )
    else
      StateCommit.commit(state, player)
    end
  end

  defp park_swing(%SessionState{parked_swing: nil} = state, holder, token, finish) do
    parked = %{token: token, monitor: Process.monitor(holder), finish: finish, inputs: []}
    {:noreply, %{state | parked_swing: parked}}
  end

  @doc """
  Queues an owner action, stamped with its arrival time, for replay in arrival
  order without re-sending it to the mailbox.
  """
  @spec defer_input(SessionState.t(), (SessionState.t() -> tuple())) ::
          {:noreply, SessionState.t()}
  def defer_input(state, input) do
    arrived_at = System.monotonic_time(:millisecond)
    {:noreply, update_in(state.parked_swing.inputs, &[{arrived_at, input} | &1])}
  end

  @doc """
  Queues a hit whose landing timer fired while a swing is parked, at its own
  landing time rather than when the session read the timer.
  """
  @spec defer_landing(SessionState.t(), integer()) :: {:noreply, SessionState.t()}
  def defer_landing(state, at),
    do: {:noreply, update_in(state.parked_swing.inputs, &[{at, {:land_hits, at}} | &1])}

  @doc """
  Resumes the matching hand; queued inputs run only after the last block and the
  swing tail, in arrival order. A resumed hit takes its place among them by its
  landing time, as do hits carried over from an earlier park or whose timer
  fired while parked: it lands before the first input that arrived once it was
  due, and after them all it lands at once if due, else on its timer. An input
  that ends the session first drops it, as the player had left. An input that
  parks a new swing carries the rest, the hit included, over to that swing.
  """
  @spec resume_swing(SessionState.t(), reference()) :: tuple()
  def resume_swing(%{parked_swing: %{token: token} = parked} = state, token) do
    Process.demonitor(parked.monitor, [:flush])
    queued = parked.inputs |> Enum.reverse() |> Enum.sort_by(&queue_order/1)

    case parked.finish.(%{state | parked_swing: nil}) do
      {:await, holder, next_token, finish} ->
        parked = %{parked | monitor: Process.monitor(holder), token: next_token, finish: finish}
        {:noreply, %{state | parked_swing: parked}}

      {:landing, at, result} ->
        {before, later} = Enum.split_while(queued, fn {arrived_at, _} -> arrived_at < at end)
        replay(before ++ [{at, {:land_hits, at}} | later], result)

      result ->
        replay(queued, result)
    end
  end

  def resume_swing(state, _stale), do: {:noreply, state}

  # Queued work runs by time; a hit lands before an owner input of the same
  # millisecond, and owner inputs keep their arrival order.
  defp queue_order({stamp, {:land_hits, _at}}), do: {stamp, 0}
  defp queue_order({stamp, _input}), do: {stamp, 1}

  defp replay([_ | _] = rest, {:noreply, %SessionState{parked_swing: %{} = parked} = state}),
    do:
      {:noreply, %{state | parked_swing: %{parked | inputs: parked.inputs ++ Enum.reverse(rest)}}}

  defp replay([{at, entry} | rest], {:noreply, state}),
    do: replay(rest, run_entry(entry, at, state))

  defp replay(_rest, result), do: result

  # A hit not yet due lands on its own timer, armed when it was recorded.
  defp run_entry({:land_hits, at}, _stamp, state) do
    if at <= System.monotonic_time(:millisecond),
      do: land_hits(state, at),
      else: {:noreply, state}
  end

  # An owner input is judged at its arrival.
  defp run_entry(input, arrived_at, state) do
    case input.(%{state | input_at: arrived_at}) do
      {:noreply, state} -> {:noreply, %{state | input_at: nil}}
      {:stop, reason, state} -> {:stop, reason, %{state | input_at: nil}}
    end
  end

  # A target status caught this swing before Trifecta and damage: no damage, no
  # combo, no ammo consumed. The attacker's normal cadence continues, and the
  # swing opens the logout window like any other.
  defp handle_intercepted_attack(state, target_id, transitioned_state) do
    game_state =
      determine_post_attack_state(
        state,
        target_id,
        transitioned_state,
        AttackSpeed.current_timestamp()
      )

    {:noreply, Logout.stamp(StateCommit.commit(state, game_state))}
  end

  defp handle_successful_attack(
         state,
         target_id,
         transitioned_state,
         weapon_type,
         combo_window,
         parked_at \\ nil
       ) do
    current_timestamp = parked_at || AttackSpeed.current_timestamp()
    transitioned_state = maybe_consume_ammo(state, transitioned_state, weapon_type)
    amotion = div(compute_attack_delay(state.game_state), 2)

    transitioned_state =
      maybe_open_combo(transitioned_state, combo_window, current_timestamp, amotion)

    game_state =
      if is_nil(parked_at) or transitioned_state.action_state == :attacking do
        determine_post_attack_state(
          state,
          target_id,
          transitioned_state,
          current_timestamp,
          parked_at
        )
      else
        transitioned_state
      end

    state = StateCommit.commit(state, game_state)
    {:noreply, if(parked_at, do: state, else: Logout.stamp(state))}
  end

  defp maybe_open_combo(game_state, nil, _now, _amotion), do: game_state

  # A proc whose target refused the skill arms its skill delay and earns nothing.
  defp maybe_open_combo(game_state, {:act_delay, delay}, now, _amotion),
    do: PlayerState.delay_acts_until(game_state, now + delay)

  # A Raging Trifecta Blow proc arms its own skill delay before the swing's
  # attack delay, then earns its window from it.
  defp maybe_open_combo(game_state, {:quadruple, delay}, now, amotion) do
    game_state = PlayerState.delay_acts_until(game_state, now + delay)
    Combo.open_after_trifecta(game_state, now, amotion)
  end

  @doc "Expires a matching Monk combo window; stale generations are ignored."
  @spec handle_combo_timeout(map(), non_neg_integer()) :: {:noreply, map()}
  def handle_combo_timeout(%{game_state: game_state} = state, generation) do
    combo = Combo.expire(game_state.combo, generation, AttackSpeed.current_timestamp())
    {:noreply, %{state | game_state: %{game_state | combo: combo}}}
  end

  @doc "Expires the matching TaeKwon kick opportunity."
  @spec handle_taekwon_combo_timeout(SessionState.t(), reference()) ::
          {:noreply, SessionState.t()}
  def handle_taekwon_combo_timeout(%SessionState{game_state: game_state} = state, generation) do
    updated = TaekwonCombo.expire(game_state, generation)
    {:noreply, if(updated == game_state, do: state, else: StateCommit.commit(state, updated))}
  end

  @doc "Credits a PvP kill: bumps the counters, publishes, and persists them."
  @spec handle_pvp_kill_credit(map()) :: {:noreply, map()}
  def handle_pvp_kill_credit(%{game_state: game_state} = state) do
    updated = %{game_state | pvp_point: game_state.pvp_point + 1, pvp_won: game_state.pvp_won + 1}

    CharacterPersistence.update_character(
      game_state.character_id,
      %{pvp_point: updated.pvp_point, pvp_won: updated.pvp_won},
      async: true
    )

    {:noreply, StateCommit.commit(state, updated)}
  end

  @doc "Drops combat against a mob that despawned while this player was targeting it."
  @spec handle_mob_despawned(integer(), map()) :: {:noreply, map()}
  def handle_mob_despawned(
        mob_id,
        %{game_state: %{combat_target_id: mob_id} = game_state} = state
      ) do
    Logger.debug("Clearing combat target #{mob_id} for player #{game_state.character_id}")

    {:ok, idle} =
      game_state |> PlayerState.clear_combat_intent() |> PlayerState.transition_to(:idle)

    {:noreply, StateCommit.commit(state, idle)}
  end

  def handle_mob_despawned(_mob_id, state), do: {:noreply, state}

  defp maybe_consume_ammo(state, game_state, weapon_type) do
    if WeaponTypes.requires_ammo?(weapon_type) do
      consume_ammo(state, game_state)
    else
      game_state
    end
  end

  # Consumes one equipped arrow on a landed bow/gun attack: persists the delta and
  # tells the client. The gate in handle_attack_execution/3 guarantees an arrow is
  # equipped here; an unexpected consume failure leaves state untouched rather than
  # crashing.
  defp consume_ammo(%{connection_pid: connection_pid}, game_state) do
    char_id = game_state.character_id

    with {:ok, new_inventory, change} <- Ammo.consume_one(game_state.inventory),
         {:ok, persisted} <-
           InventoryOps.apply_change(char_id, game_state.inventory, new_inventory, change) do
      notify_ammo_removed(connection_pid, change)

      %{game_state | inventory: persisted}
      |> recalc_after_consume(char_id, change)
    else
      {:error, reason} ->
        Logger.warning("Ammo consume failed for #{char_id}: #{inspect(reason)}")
        game_state
    end
  end

  # Only a depleted stack ({:removed, _}) changes stats: the ammo slot clears, so
  # rebuild from the now-current equipped items to drop the arrow's ATK/element. A
  # plain decrement ({:reduced, ...}) leaves equipment identical, so the per-shot
  # recalc is skipped on the attack hot path.
  defp recalc_after_consume(game_state, _char_id, {:removed, _index}) do
    equipped = Map.values(Inventory.equipped_items(game_state.inventory))
    StatusManager.recalculate_stats(game_state, equipped: equipped)
  end

  defp recalc_after_consume(game_state, _char_id, {:reduced, _index, _left}), do: game_state

  defp notify_ammo_removed(connection_pid, {:removed, index}),
    do: MessageRouter.send_to(connection_pid, InventoryView.item_removed(index, 1))

  defp notify_ammo_removed(connection_pid, {:reduced, index, _left}),
    do: MessageRouter.send_to(connection_pid, InventoryView.item_removed(index, 1))

  defp determine_post_attack_state(
         state,
         target_id,
         transitioned_state,
         current_timestamp,
         parked_at \\ nil
       ) do
    if state.game_state.combat_action_type == 7 do
      schedule_next_auto_attack(transitioned_state, target_id, current_timestamp, parked_at)
    else
      {:ok, idle_state} = PlayerState.transition_to(transitioned_state, :idle)
      attack_delay = compute_attack_delay(state.game_state)
      PlayerState.arm_attack_delay(idle_state, attack_delay, current_timestamp)
    end
  end

  @doc """
  Arms the delays a parried hit leaves on the parrying player, the same as its
  own attack: the next attack waits a full attack delay and skills the attack
  motion plus the motion at the job's fastest ASPD (`PlayerState.arm_attack_delay/3`).
  A continuous attack's next swing waits for it.
  """
  @spec handle_parry(SessionState.t()) :: {:noreply, SessionState.t()}
  def handle_parry(%{game_state: game_state} = state) do
    delayed =
      PlayerState.arm_attack_delay(
        game_state,
        compute_attack_delay(game_state),
        AttackSpeed.current_timestamp()
      )

    {:noreply, StateCommit.commit(state, delayed)}
  end

  # Attack delay (amotion) in ms. While a cast is in flight a Free Caster's
  # attack motion is rescaled by the renewal factor `5 * (lv + 10) / 100`
  # (neutral at level 10, faster below it), applied at the point of use and
  # scoped to the cast, exactly like the Free Cast walk penalty. No cast in
  # flight, or no Free Cast, leaves the base ASPD delay untouched.
  @spec compute_attack_delay(map()) :: non_neg_integer()
  defp compute_attack_delay(game_state) do
    game_state.stats
    |> AttackSpeed.calculate_delay_from_stats()
    |> apply_freecast_amotion(game_state)
  end

  defp apply_freecast_amotion(delay, %{casting: nil}), do: delay

  defp apply_freecast_amotion(delay, game_state) do
    case SaFreecast.level(game_state) do
      0 -> delay
      level -> SaFreecast.attack_delay(level, delay)
    end
  end

  # Continuous (action 7) attacks are server-driven: keep the target locked and
  # arm the next swing on ASPD cadence. The loop resumes in
  # `handle_auto_attack/2` when the timer fires.
  defp schedule_next_auto_attack(game_state, target_id, current_timestamp, parked_at) do
    attack_delay = compute_attack_delay(game_state)

    remaining =
      if parked_at,
        do: max(parked_at + attack_delay - AttackSpeed.current_timestamp(), 0),
        else: attack_delay

    timer_ref = schedule_attack(target_id, remaining)

    %{game_state | combat_target_id: target_id, combat_action_type: 7}
    |> PlayerState.arm_attack_delay(attack_delay, current_timestamp)
    |> PlayerState.set_continuous_timer(timer_ref)
  end

  defp handle_target_out_of_range(state, target_id, transitioned_state) do
    case get_target_position(state.game_state, target_id) do
      {:ok, {new_x, new_y}} ->
        updated_state = %{state | game_state: transitioned_state}

        initiate_combat_movement(
          updated_state,
          target_id,
          state.game_state.combat_action_type,
          {new_x, new_y}
        )

      {:error, _reason} ->
        Logger.warning("Target no longer exists - clearing combat")
        return_to_idle_from_combat(state, transitioned_state)
    end
  end

  defp handle_attack_failure(state, transitioned_state, reason) do
    Logger.warning("Attack failed with reason: #{inspect(reason)}")
    {:ok, idle_state} = PlayerState.transition_to(transitioned_state, :idle)
    {:noreply, StateCommit.commit(state, idle_state)}
  end

  defp return_to_idle_from_combat(state, transitioned_state) do
    updated_game_state = PlayerState.clear_combat_intent(transitioned_state)
    {:ok, idle_state} = PlayerState.transition_to(updated_game_state, :idle)
    {:noreply, StateCommit.commit(state, idle_state)}
  end

  # Out of range, the player walks toward the target, unless it holds Running:
  # only its run moves it.
  defp approach_target(state, target_id, action_type, target_pos) do
    if Running.active?(state.game_state),
      do: {:noreply, state},
      else: initiate_combat_movement(state, target_id, action_type, target_pos)
  end

  defp initiate_combat_movement(state, target_id, action_type, {target_x, target_y}) do
    with {:ok, combat_context} <- prepare_combat_context(state, {target_x, target_y}),
         {:ok, map_data} <- MapCache.get(state.game_state.map_name) do
      handle_pathfinding_to_target(state, target_id, action_type, combat_context, map_data)
    else
      {:error, reason} ->
        Logger.error("Failed to initiate combat movement: #{inspect(reason)}")
        {:noreply, state}
    end
  end

  defp prepare_combat_context(state, {target_x, target_y}) do
    attack_range = Stats.attack_range(state.game_state.stats)
    current_pos = {state.game_state.x, state.game_state.y}

    case pick_attack_cell(state, {target_x, target_y}) do
      nil ->
        {:error, :no_attack_cell}

      optimal_pos ->
        {:ok,
         %{
           current_pos: current_pos,
           target_pos: {target_x, target_y},
           optimal_pos: optimal_pos,
           attack_range: attack_range
         }}
    end
  end

  defp pick_attack_cell(state, target) do
    game_state = state.game_state
    from = {game_state.x, game_state.y}
    walkable? = &Cell.traversable?(game_state.map_name, &1, &2)

    AttackPositioning.adjacent_attack_cell(from, target, walkable?)
  end

  defp handle_pathfinding_to_target(state, target_id, action_type, context, map_data) do
    case Pathfinding.rewalk_path(map_data, context.current_pos, context.optimal_pos) do
      {:ok, [_ | _] = _path} ->
        move_to_optimal_position(state, target_id, action_type, context)

      {:ok, []} ->
        handle_already_at_optimal_position(state, target_id, action_type, context, map_data)

      {:error, reason} ->
        Logger.warning("No path to target for combat: #{inspect(reason)}")
        {:noreply, state}
    end
  end

  defp move_to_optimal_position(state, target_id, action_type, context) do
    game_state =
      PlayerState.set_combat_intent(
        state.game_state,
        target_id,
        action_type,
        context.target_pos
      )

    case PlayerState.transition_to(game_state, :combat_moving) do
      {:ok, transitioned_state} ->
        updated_state = %{state | game_state: transitioned_state}

        MovementHandler.handle_request_move(
          updated_state,
          elem(context.optimal_pos, 0),
          elem(context.optimal_pos, 1),
          combat_initiated: true
        )

      {:error, :invalid_transition} ->
        Logger.error("FAILED to transition to combat_moving from #{game_state.action_state}")
        {:noreply, state}
    end
  end

  defp handle_already_at_optimal_position(state, target_id, action_type, context, map_data) do
    case check_attack_range(state, target_id) do
      {:in_range, _} ->
        execute_immediate_attack(state, target_id)

      {:out_of_range, _target_pos} ->
        handle_position_adjustment(state, target_id, action_type, context, map_data)

      {:error, reason} ->
        Logger.warning("Target check failed: #{inspect(reason)}")
        {:noreply, state}
    end
  end

  defp handle_position_adjustment(state, target_id, action_type, context, map_data) do
    {target_x, target_y} = context.target_pos
    {current_x, current_y} = context.current_pos

    adjusted_pos = calculate_adjusted_position({current_x, current_y}, {target_x, target_y})

    case Pathfinding.rewalk_path(map_data, context.current_pos, adjusted_pos) do
      {:ok, [_ | _] = _short_path} ->
        move_to_adjusted_position(state, target_id, action_type, context, adjusted_pos)

      _ ->
        Logger.warning("Cannot adjust position, attempting attack anyway")
        execute_immediate_attack(state, target_id)
    end
  end

  defp calculate_adjusted_position({current_x, current_y}, {target_x, target_y}) do
    dx = if target_x > current_x, do: 1, else: if(target_x < current_x, do: -1, else: 0)
    dy = if target_y > current_y, do: 1, else: if(target_y < current_y, do: -1, else: 0)
    {current_x + dx, current_y + dy}
  end

  defp move_to_adjusted_position(state, target_id, action_type, context, {adjusted_x, adjusted_y}) do
    game_state =
      PlayerState.set_combat_intent(
        state.game_state,
        target_id,
        action_type,
        context.target_pos
      )

    case PlayerState.transition_to(game_state, :combat_moving) do
      {:ok, transitioned_state} ->
        updated_state = %{state | game_state: transitioned_state}

        MovementHandler.handle_request_move(updated_state, adjusted_x, adjusted_y,
          combat_initiated: true
        )

      {:error, :invalid_transition} ->
        Logger.warning("Cannot transition to combat_moving for adjustment")
        {:noreply, state}
    end
  end
end
