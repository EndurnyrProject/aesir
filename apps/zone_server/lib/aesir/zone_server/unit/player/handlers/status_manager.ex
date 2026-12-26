defmodule Aesir.ZoneServer.Unit.Player.Handlers.StatusManager do
  @moduledoc """
  Handles player status effect operations including application, removal, and queries.
  Extracted from PlayerSession to improve modularity and maintainability.
  """

  alias Aesir.Commons.StatusParams
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit
  alias Aesir.ZoneServer.Mmo.Skill.Caster.Player, as: PlayerCaster
  alias Aesir.ZoneServer.Mmo.Skill.Passives
  alias Aesir.ZoneServer.Mmo.Skills.Sage.SaFreecast
  alias Aesir.ZoneServer.Mmo.Skills.Thief.TfMiss
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.WalkSpeed
  alias Aesir.ZoneServer.Unit.Inventory.Weight
  alias Aesir.ZoneServer.Unit.Player.Handlers.DyeHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SitHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.StateCommit
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.Player.Stats.EquipmentFold
  alias Aesir.ZoneServer.Unit.Player.StatusSync

  @doc """
  Handles applying a status effect to the player.

  ## Parameters
    - status_id: The status effect ID
    - status_params: Keyword list containing status parameters
    - state: The player session state
    
  ## Returns
    - {:reply, :ok, updated_state} - Success with stat recalculation
    - {:reply, {:error, reason}, state} - Failure (e.g., immunity)
  """
  @spec handle_apply_status(atom(), keyword(), map()) ::
          {:reply, :ok | {:error, term()}, map()}
  def handle_apply_status(status_id, status_params, %{game_state: game_state} = state) do
    restore_looks = DyeHandler.restore_looks(game_state, status_id, status_params)

    case Interpreter.apply_status_with_events(
           :player,
           game_state.character_id,
           status_id,
           status_params
         ) do
      {:ok, events} ->
        {:reply, :ok, settle_applied(state, restore_looks, events)}

      {:error, reason, events} ->
        {:reply, {:error, reason}, settle_applied(state, restore_looks, events)}
    end
  end

  defp settle_applied(state, restore_looks, events) do
    state
    |> DyeHandler.show_restore_looks(restore_looks, events)
    |> refresh_events(events)
  end

  @doc """
  Handles removing a status effect from the player.

  ## Parameters
    - status_id: The status effect ID to remove
    - state: The player session state
    
  ## Returns
    - {:reply, :ok, updated_state} - Success with stat recalculation
  """
  @spec handle_remove_status(atom(), map()) :: {:reply, :ok, map()}
  def handle_remove_status(status_id, %{game_state: game_state} = state) do
    {:ok, events} =
      Interpreter.remove_status_with_events(:player, game_state.character_id, status_id,
        owner_refresh: :defer
      )

    {:reply, :ok, refresh_events(state, events)}
  end

  @doc """
  Handles getting all active status effects for the player.

  ## Parameters
    - state: The player session state
    
  ## Returns
    - {:reply, statuses, state} - Returns list of active statuses
  """
  def handle_get_active_statuses(%{game_state: game_state} = state) do
    statuses = StatusStorage.get_unit_statuses(:player, game_state.character_id)
    {:reply, statuses, state}
  end

  @doc """
  Handles checking if a player has a specific status effect.

  ## Parameters
    - status_id: The status effect ID to check
    - state: The player session state
    
  ## Returns
    - {:reply, has_status, state} - Returns boolean indicating presence
  """
  def handle_has_status(status_id, %{game_state: game_state} = state) do
    has_status = StatusStorage.has_status?(:player, game_state.character_id, status_id)
    {:reply, has_status, state}
  end

  @doc "Refreshes one committed status mutation through its selected calculation channels."
  @spec refresh_status(SessionState.t(), atom(), :apply | :removed) :: SessionState.t()
  def refresh_status(state, status_id, event), do: refresh_events(state, [{status_id, event}])

  @doc "Reconciles committed status mutations, publishing only changes to the owner's numeric state."
  @spec refresh_events(SessionState.t(), [Interpreter.status_event()]) :: SessionState.t()
  def refresh_events(state, []), do: state

  def refresh_events(%{game_state: previous} = state, events) do
    updated = PlayerCaster.refresh_status_events(previous, events)

    if published_stats(updated.stats) != published_stats(previous.stats) do
      StatusSync.send_stat_updates(state.connection_pid, updated.stats)
    end

    publish_weight(state, previous.stats, updated.stats)
    publish_speed(state, previous, updated)

    state
    |> StateCommit.commit(updated)
    |> DyeHandler.settle_events(events)
    |> SitHandler.settle_events(events)
  end

  defp published_stats(stats),
    do:
      Map.take(stats, [:base_stats, :derived_stats, :combat_stats, :current_state, :progression])

  @doc """
  Performs an explicit full stat and walk-speed reconciliation and sends changes
  to the client. Status-specific mutations use `refresh_events/2` so an empty
  or partial selection does not accidentally trigger a full recalculation.
  """
  @spec recalculate_after_status_change(map()) :: map()
  def recalculate_after_status_change(%{game_state: game_state} = state) do
    if DelayedHit.pending?({:player, game_state.character_id}),
      do: StateCommit.commit(state, hold(game_state)),
      else: recalculate_from(state, game_state)
  end

  @doc """
  Recalculates the session's player in full even while landings are pending,
  clearing a held recalculation.
  """
  @spec force_recalculate(SessionState.t()) :: SessionState.t()
  def force_recalculate(%{game_state: game_state} = state),
    do: recalculate_from(state, game_state)

  @doc """
  Recalculates `player`'s stats in full, unless a pending landing of the player
  holds it: then only the worn equipment is recorded (`:equipped`), the stats
  keep their values and the recalculation is marked held, to run once the last
  landing lands.

  ## Options
    - `:equipped` - the equipped inventory rows to fold, when they changed.
    - `:map_name` - the map to calculate for, when it is not the registered one.
  """
  @spec recalculate_stats(PlayerState.t(), keyword()) :: PlayerState.t()
  def recalculate_stats(%PlayerState{} = player, opts \\ []) do
    equipped = Keyword.get(opts, :equipped)

    cond do
      not DelayedHit.pending?({:player, player.character_id}) ->
        %{player | stats: calculate(player, equipped, Keyword.fetch(opts, :map_name))}

      is_nil(equipped) ->
        hold(player)

      true ->
        hold(%{player | stats: EquipmentFold.wear(player.stats, equipped, player.map_name)})
    end
  end

  @doc "Marks `player`'s full recalculation as held by a pending landing."
  @spec hold(PlayerState.t()) :: PlayerState.t()
  def hold(%PlayerState{} = player), do: put_in(player.stats.recalc_held, true)

  @doc """
  Recalculates `player`'s stats in full even while landings are pending,
  folding `:equipped` when given.
  """
  @spec force_recalculate_stats(PlayerState.t(), keyword()) :: PlayerState.t()
  def force_recalculate_stats(%PlayerState{} = player, opts \\ []),
    do: %{player | stats: calculate(player, Keyword.get(opts, :equipped), :error)}

  defp calculate(player, equipped, {:ok, map_name}),
    do: Calculator.calculate_stats(player.stats, player.character_id, equipped, map_name)

  defp calculate(player, nil, :error),
    do: Calculator.calculate_stats(player.stats, player.character_id)

  defp calculate(player, equipped, :error),
    do: Calculator.calculate_stats(player.stats, player.character_id, equipped)

  @doc """
  Recalculates `player`, a newer state of the session's player, in full and
  publishes the result once, against the session's committed state.
  """
  @spec recalculate_from(SessionState.t(), PlayerState.t()) :: SessionState.t()
  def recalculate_from(state, player) do
    commit_recalculated_stats(
      state,
      player,
      Calculator.calculate_stats(player.stats, player.character_id)
    )
  end

  @doc """
  Refreshes the stats a warp changed by ending the statuses a move ends, for
  a movement step that runs before the warp's queued full recalculation.

  Those statuses end on the source map, so the refresh keeps the worn
  equipment bonuses already folded and computes the map-dependent values for
  `source_map`. HP and SP clamp to the maximum computed here; the queued full
  recalculation later applies the destination's bonuses without restoring
  what was clamped.
  """
  @spec refresh_after_warp(SessionState.t(), String.t()) :: SessionState.t()
  def refresh_after_warp(%{game_state: game_state} = state, source_map) do
    stats =
      game_state.stats
      |> Calculator.apply_status_effects(game_state.character_id)
      |> Calculator.calculate_derived_stats(game_state.character_id)
      |> Calculator.calculate_combat_stats(source_map)

    commit_recalculated_stats(state, game_state, stats)
  end

  defp commit_recalculated_stats(%{game_state: previous} = state, player, updated_stats) do
    updated_walk_speed = walk_speed_for(updated_stats)

    if Stats.changed?(updated_stats, previous.stats) do
      StatusSync.send_stat_updates(state.connection_pid, updated_stats)
    end

    updated = %{player | stats: updated_stats, walk_speed: updated_walk_speed}
    publish_weight(state, previous.stats, updated.stats)
    publish_speed(state, previous, updated)
    StateCommit.commit(state, updated)
  end

  defp publish_weight(state, before, current) do
    if Map.get(before.modifiers, :knowledge, 0) != Map.get(current.modifiers, :knowledge, 0),
      do:
        StatusSync.send_param(
          state.connection_pid,
          StatusParams.max_weight(),
          Weight.max_weight(current)
        )
  end

  # A released hold's speed is published by its commit (`StateCommit`).
  defp publish_speed(
         _state,
         %PlayerState{stats: %{recalc_held: true}},
         %PlayerState{stats: %{recalc_held: false}}
       ),
       do: :ok

  defp publish_speed(state, previous, updated) do
    speed = current_walk_speed(updated)

    if speed != current_walk_speed(previous),
      do: StatusSync.send_param(state.connection_pid, StatusParams.speed(), speed)
  end

  @doc """
  The player's walk speed (ms per straight cell) for a stats snapshot, through
  `WalkSpeed.calculate/3` from the base 150.

  The player terms: Tunnel Drive's slow while hidden, Chase Walk's haste,
  the Improve Dodge haste, and the item speed. The item speed is the strongest
  bonus speed rate (equipment or a speed potion, never below 0) plus the summed
  additive speed rate. `cast_speed_rate` is Free Cast's speed rate while a
  cast is in flight, 0 otherwise.
  """
  @spec walk_speed_for(Stats.t(), non_neg_integer()) :: pos_integer()
  def walk_speed_for(stats, cast_speed_rate \\ 0) do
    WalkSpeed.calculate(PlayerState.base_walk_speed(), stats.modifiers.status_effects, %{
      tunnel_drive_slow: tunnel_drive_slow(stats),
      chase_walk_haste: stats.modifiers.chase_walk_haste,
      item_speed: item_speed(stats),
      improve_dodge_haste: TfMiss.move_haste(stats),
      cast_speed_rate: cast_speed_rate
    })
  end

  @doc """
  The player's walk speed right now: `walk_speed`, or while a cast is in
  flight with Free Cast learned, the speed under Free Cast's rate.
  """
  @spec current_walk_speed(PlayerState.t()) :: pos_integer()
  def current_walk_speed(%PlayerState{casting: nil} = game_state), do: game_state.walk_speed

  def current_walk_speed(%PlayerState{} = game_state) do
    case SaFreecast.level(game_state) do
      0 -> game_state.walk_speed
      level -> walk_speed_for(game_state.stats, SaFreecast.speed_rate(level))
    end
  end

  defp tunnel_drive_slow(stats) do
    if Stats.get_status_flag(stats, :hiding), do: Passives.hidden_move_speed(stats), else: 0
  end

  defp item_speed(stats) do
    speed_rate =
      stats
      |> Stats.get_equipment_modifier(:movement_speed)
      |> max(Stats.get_status_modifier(stats, :speed_rate_bonus))
      |> max(0)

    speed_rate + Stats.get_equipment_modifier(stats, :movement_speed_add)
  end
end
