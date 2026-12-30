defmodule Aesir.ZoneServer.Unit.Player.Handlers.EquipProcHandler do
  @moduledoc """
  Owns equipment autobonus generations and the scripts worn equipment runs
  outside the stat calculation (put-on and unequip scripts) inside the
  player's session process.
  """

  require Logger

  alias Aesir.ZoneServer.Mmo.ItemManagement.EquipScript
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.SplitStatus
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Unit.Pet.Clock
  alias Aesir.ZoneServer.Unit.Player.Handlers.DyeHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.HealthHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatusManager
  alias Aesir.ZoneServer.Unit.Player.HatEffects
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.SessionTimers
  alias Aesir.ZoneServer.Unit.Player.SkillListView
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.EquipmentFold

  @doc """
  Activates an autobonus registration: runs its other script, marks it active
  under a fresh generation, and forces a full recalculation, whose equipment
  fold runs the bonus script (and queues its effects). The expiry message is
  tagged with the generation, so only the latest activation's expiry ends it.
  A pet registration's timer is also kept in the pet runtime, replacing (and
  cancelling) the previous activation's, so freeing the pet cancels it. A
  registration that changed source since the trigger was dispatched is a
  no-op.
  """
  @spec activate(SessionState.t(), Stats.autobonus_key(), Stats.autobonus_source_identity()) ::
          {:noreply, SessionState.t()}
  def activate(%{game_state: %{stats: stats}} = state, key, expected_source_identity) do
    case Map.fetch(stats.equip_autobonuses, key) do
      {:ok, %{source_identity: ^expected_source_identity} = registration} ->
        granted_skills = Stats.granted_skills(stats)
        generation = System.unique_integer([:monotonic, :positive])
        state = apply_activation_effects(registration.secondary_effects, state, registration, key)
        stats = state.game_state.stats
        active = Map.put(stats.active_autobonuses, key, generation)
        stats = Stats.force_full_recalculation(%{stats | active_autobonuses: active})
        state = %{state | game_state: %{state.game_state | stats: stats}}
        state = recalculate_and_sync_skills(state, granted_skills)

        timer =
          SessionTimers.send_after(
            {:equip_autobonus_expire, key, generation},
            registration.duration_ms
          )

        {:noreply, track_pet_timer(state, key, timer)}

      _stale_or_missing ->
        {:noreply, state}
    end
  end

  @doc """
  Ends the activation tagged `generation` with a forced full recalculation; a
  stale generation or a registration that is gone is a no-op.
  """
  @spec expire(SessionState.t(), Stats.autobonus_key(), pos_integer()) ::
          {:noreply, SessionState.t()}
  def expire(%{game_state: %{stats: stats}} = state, key, generation) do
    with {:ok, _registration} <- Map.fetch(stats.equip_autobonuses, key),
         ^generation <- Map.get(stats.active_autobonuses, key) do
      granted_skills = Stats.granted_skills(stats)
      active = Map.delete(stats.active_autobonuses, key)
      stats = Stats.force_full_recalculation(%{stats | active_autobonuses: active})
      state = %{state | game_state: %{state.game_state | stats: stats}}
      {:noreply, state |> untrack_pet_timer(key) |> recalculate_and_sync_skills(granted_skills)}
    else
      _stale_or_missing -> {:noreply, state}
    end
  end

  defp track_pet_timer(%{pet_runtime: runtime} = state, {:pet, _ordinal} = key, timer) do
    Clock.cancel(Map.get(runtime.autobonus_timers, key))
    timers = Map.put(runtime.autobonus_timers, key, timer)
    %{state | pet_runtime: %{runtime | autobonus_timers: timers}}
  end

  defp track_pet_timer(state, _key, _timer), do: state

  defp untrack_pet_timer(%{pet_runtime: runtime} = state, {:pet, _ordinal} = key) do
    timers = Map.delete(runtime.autobonus_timers, key)
    %{state | pet_runtime: %{runtime | autobonus_timers: timers}}
  end

  defp untrack_pet_timer(state, _key), do: state

  @doc """
  Performs, in order, the side effects of the scripts a full calculation ran
  (`Stats.script_effects`): the active autobonus programs' and the worn
  scripts'. They run in this turn as the reference runs them inside the
  calculation, with its unavoidable script start, and a started or ended
  status refreshes the owner through its own calculation flags.
  """
  @spec perform_script_effects(SessionState.t(), [EquipScript.effect()]) :: SessionState.t()
  def perform_script_effects(state, effects) do
    Enum.reduce(effects, state, fn effect, state ->
      {state, events} = run_effect(effect, state, :script, :script)
      StatusManager.refresh_events(state, events)
    end)
  end

  @doc "Reconciles changed put-on and unequip script sources; unchanged equipment is a no-op."
  @spec reconcile_inventory_change(SessionState.t()) :: {:noreply, SessionState.t()}
  def reconcile_inventory_change(%{game_state: %{stats: stats}} = state) do
    if state.put_on_items == Map.new(EquipmentFold.put_on_items(stats)) and
         state.applied_unequip_effects == stats.unequip_effects do
      {:noreply, state}
    else
      reconcile_statuses(state)
    end
  end

  @doc """
  Runs the scripts the reference runs when worn rows come off and go on: the
  unequip scripts of every item and card no longer worn (or refined, which
  takes the row off and puts it back on), in worn order, then the put-on
  scripts of every row worn since the last reconciliation (every worn row at
  login). Then recalculates as a status change does: a pending landing holds
  it.
  """
  @spec reconcile_statuses(SessionState.t()) :: {:noreply, SessionState.t()}
  def reconcile_statuses(%{game_state: game_state} = state) do
    current_cleanups = game_state.stats.unequip_effects
    current_put_on = EquipmentFold.put_on_items(game_state.stats)
    previous_granted_skills = Stats.granted_skills(game_state.stats)

    state =
      state.applied_unequip_effects
      |> removed_cleanups(current_cleanups)
      |> Enum.reduce(state, &apply_cleanup/2)

    state =
      current_put_on
      |> Enum.reject(fn {row_id, refine} -> Map.get(state.put_on_items, row_id) == refine end)
      |> Enum.reduce(state, &put_on/2)

    state = %{
      state
      | put_on_items: Map.new(current_put_on),
        applied_unequip_effects: current_cleanups
    }

    {:noreply,
     recalculate_and_sync_skills(
       state,
       previous_granted_skills,
       &StatusManager.recalculate_after_status_change/1
     )}
  end

  defp put_on({row_id, _refine}, %{game_state: game_state} = state) do
    game_state.stats
    |> EquipmentFold.put_on_effects(row_id, wearer_inputs(game_state))
    |> Enum.reduce(state, &apply_hook_effect/2)
  end

  defp wearer_inputs(game_state),
    do: %{character_info: game_state, map_name: game_state.map_name}

  defp removed_cleanups(previous, current) do
    previous
    |> Enum.reject(fn {key, cleanup} ->
      case Map.fetch(current, key) do
        {:ok, retained} -> Map.get(cleanup, :refine) == Map.get(retained, :refine)
        :error -> false
      end
    end)
    |> Enum.sort_by(fn {_key, cleanup} -> cleanup.source_order end)
  end

  # Each script sees the state the ones before it left.
  defp apply_cleanup({_key, cleanup}, %{game_state: game_state} = state) do
    game_state.stats
    |> EquipmentFold.unequip_effects(cleanup, wearer_inputs(game_state))
    |> Enum.reduce(state, &apply_hook_effect/2)
  end

  # A put-on or unequip script runs outside the stat calculation: the owner
  # settles each effect's events in this turn, so an end that draws the
  # palette is ordered against the owner's other palette writes, and the
  # reconciliation recalculates afterwards.
  defp apply_hook_effect(effect, state) do
    {state, events} = run_effect(effect, state, :hook, :hook)
    DyeHandler.settle_events(state, events)
  end

  defp run_effect({:status_start, status, duration, value}, state, start, source) do
    case start_owned_status(status, duration, value, state, start) do
      {:ok, events} ->
        {state, events}

      {:error, reason, events} ->
        Logger.warning(rejection(status, reason, state, source))
        {state, events}
    end
  end

  defp run_effect({:status_end, status}, state, _start, _source) do
    events =
      remove_script_status_with_events(state.game_state.character_id, status,
        owner_refresh: :defer
      )

    {state, events}
  end

  defp run_effect({:hat_effect, id, enabled?}, state, _start, _source),
    do: {HatEffects.set(state, id, enabled?), []}

  defp run_effect({:heal, hp, sp}, state, _start, _source) do
    {:noreply, state} = HealthHandler.apply_forced_heal(hp, sp, state)
    {state, []}
  end

  defp rejection(status, reason, state, :hook),
    do:
      "Equipment status #{status} rejected for player " <>
        "#{state.game_state.character_id}: #{inspect(reason)}"

  defp rejection(status, reason, state, :script),
    do:
      "Equipment script status #{status} rejected for player " <>
        "#{state.game_state.character_id}: #{inspect(reason)}"

  defp rejection(status, reason, _state, {registration, key}),
    do:
      "Equipment autobonus status #{status} rejected for source " <>
        "#{inspect(registration.source_identity)}, secondary proc key #{inspect(key)}: " <>
        inspect(reason)

  # A put-on or unequip script starts its statuses with their duration kept
  # (it runs as the server's own script); a script run by the stat
  # calculation or an autobonus starts them unavoidably.
  defp start_owned_status(status, duration, value, %{game_state: game_state}, start) do
    character_id = game_state.character_id

    params =
      [caster_id: character_id, val1: value, duration: duration, owner_refresh: :defer] ++
        start_flag(start)

    with {:ok, status, params} <- SplitStatus.script_start(status, character_id, params),
         {:ok, events} <-
           Interpreter.apply_status_with_events(:player, character_id, status, params) do
      {:ok, events}
    else
      :none -> {:error, :no_variant, []}
      {:error, reason, events} -> {:error, reason, events}
    end
  end

  defp start_flag(:hook), do: [no_tick_def: true]
  defp start_flag(:script), do: [no_avoid: true]

  # The activation script runs as the stat calculation's scripts do; the
  # forced recalculation that follows refreshes the owner.
  defp apply_activation_effects(effects, state, registration, key) do
    Enum.reduce(effects, state, fn effect, state ->
      {state, events} = run_effect(effect, state, :script, {registration, key})
      DyeHandler.settle_events(state, events)
    end)
  end

  # An autobonus activation or expiry recalculates in full even while a pending
  # landing holds recalculations; a status started or ended is held by one.
  defp recalculate_and_sync_skills(
         state,
         previous_granted_skills,
         recalculate \\ &StatusManager.force_recalculate/1
       ) do
    state = recalculate.(state)

    if Stats.granted_skills(state.game_state.stats) != previous_granted_skills do
      MessageRouter.send_to(state.connection_pid, SkillListView.build(state.game_state))
    end

    state
  end

  # An item script names a status the way the reference does; a status Aesir
  # splits into variants starts the one the values select and ends whichever
  # is held, and a status a script cannot end stays.
  defp remove_script_status_with_events(character_id, status, opts) do
    Enum.flat_map(SplitStatus.script_end(status), fn member ->
      {:ok, events} = Interpreter.remove_status_with_events(:player, character_id, member, opts)
      events
    end)
  end
end
