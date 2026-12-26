defmodule Aesir.ZoneServer.Unit.Player.StateCommit do
  @moduledoc """
  Publishes an authoritative player-state commit to shared runtime views.
  """

  require Logger

  alias Aesir.Commons.StatusParams
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.Skill.Learned
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo
  alias Aesir.ZoneServer.Mmo.Skills.Sage.SaFreecast
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgDevil
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Unit.Inventory.Weight
  alias Aesir.ZoneServer.Unit.Player.GuildSync
  alias Aesir.ZoneServer.Unit.Player.Handlers.EquipProcHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.FameHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.HealthHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatusManager
  alias Aesir.ZoneServer.Unit.Player.Handlers.VisibilityHandler
  alias Aesir.ZoneServer.Unit.Player.PartySync
  alias Aesir.ZoneServer.Unit.Player.PlayerEvents
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.SkillListView
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.StatusSync
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @performing_script_effects {__MODULE__, :performing_script_effects}

  @doc """
  Commits `game_state` to the unit registry and party view, then returns the
  session carrying that state.

  Party and guild synchronization are best-effort and never roll back the
  authoritative session or registry state.

  A cast starting or ending for a player who knows Free Cast changes its
  current walk speed (`StatusManager.current_walk_speed/1`); the new speed is
  sent to the client when it differs. Equipment/status Intravision transitions
  refresh only this observer's already-visible concealed units after publication.
  A Tumbling window opening or ending sends the client its skill list again,
  with Flying Kick's aim (`SkillListView`), as does a recalculation that changed
  the TaeKwon ranker's levels (`Stats.ranker_skills`) or the skills a soul link
  lends (`Stats.link_skills`); when the ranker's levels changed the learned ones
  too (Basic Skill raised to its cap), those are stored.

  The side effects of the scripts the full calculations since the last commit
  ran (`Stats.script_effects`) are performed once, after the state without
  them is committed. A calculation those effects cause in turn (a status they
  start recalculating its holder) runs no script again: the reference's
  nested calculations, cut short by its recursion guard, leave the same
  statuses.
  """
  @spec commit(SessionState.t(), PlayerState.t()) :: SessionState.t()
  def commit(
        session,
        %PlayerState{stats: %Stats{script_effects: [_ | _] = effects} = stats} = game_state
      ) do
    committed = commit(session, %{game_state | stats: %{stats | script_effects: []}})

    if Process.get(@performing_script_effects) do
      committed
    else
      Process.put(@performing_script_effects, true)
      performed = EquipProcHandler.perform_script_effects(committed, effects)
      Process.delete(@performing_script_effects)
      performed
    end
  end

  def commit(session, %PlayerState{pending_drain_damages: [_ | _] = damages} = game_state) do
    committed = commit(session, %{game_state | pending_drain_damages: []})

    Enum.reduce(Enum.reverse(damages), committed, fn damage, state ->
      {:noreply, settled} = HealthHandler.settle_script_damage(damage, state)
      settled
    end)
  end

  def commit(%{game_state: %PlayerState{} = previous} = session, %PlayerState{} = game_state) do
    game_state = FameHandler.drain(Map.get(session, :connection_pid), game_state)
    game_state = released_walk_speed(session, previous, game_state)
    UnitRegistry.update_unit_state(:player, game_state.character_id, game_state)
    sync_cast_speed(session, previous, game_state)
    sync_tumble_aim(session, previous, game_state)
    SgDevil.sync(Map.get(session, :connection_pid), game_state, previous)
    store_ranker_basic_skill(previous, game_state)
    sync_lent_skills(session, previous, game_state)
    sync_released_hold(session, previous, game_state)

    case PartySync.sync(previous, game_state) do
      :ok ->
        :ok

      {:error, reason} ->
        Logger.warning(
          "Failed to synchronize party state for character #{game_state.character_id}: #{inspect(reason)}"
        )
    end

    case GuildSync.sync(previous, game_state) do
      :ok ->
        :ok

      {:error, reason} ->
        Logger.warning(
          "Failed to synchronize guild state for character #{game_state.character_id}: #{inspect(reason)}"
        )
    end

    committed = %{session | game_state: game_state}

    if PlayerState.intravision?(previous) != PlayerState.intravision?(game_state),
      do: VisibilityHandler.refresh_concealment(committed),
      else: committed
  end

  defp sync_cast_speed(session, %PlayerState{casting: before}, %PlayerState{casting: now} = state)
       when is_nil(before) != is_nil(now) do
    if SaFreecast.known?(state) do
      speed = StatusManager.current_walk_speed(state)
      before_speed = StatusManager.current_walk_speed(%{state | casting: before})

      if speed != before_speed,
        do: StatusSync.send_param(session.connection_pid, StatusParams.speed(), speed)
    end

    :ok
  end

  defp sync_cast_speed(_session, _previous, _game_state), do: :ok

  # A Tumbling window opening or ending turns Flying Kick's aim for the client.
  defp sync_tumble_aim(session, previous, game_state) do
    connection_pid = Map.get(session, :connection_pid)

    if is_pid(connection_pid) and
         TaekwonCombo.tumble_aim?(previous) != TaekwonCombo.tumble_aim?(game_state),
       do: MessageRouter.send_to(connection_pid, SkillListView.build(game_state))

    :ok
  end

  defp store_ranker_basic_skill(previous, game_state) do
    learned = learned_skills(game_state)

    if lent(previous, :ranker_skills) != lent(game_state, :ranker_skills) and
         learned != learned_skills(previous),
       do:
         CharacterPersistence.update_character(
           game_state.character_id,
           %{learned_skills: Learned.dump(learned)},
           async: true
         )

    :ok
  end

  defp sync_lent_skills(session, previous, game_state) do
    connection_pid = Map.get(session, :connection_pid)

    changed? =
      Enum.any?([:ranker_skills, :link_skills], &(lent(previous, &1) != lent(game_state, &1)))

    if changed? and is_pid(connection_pid),
      do: MessageRouter.send_to(connection_pid, SkillListView.build(game_state))

    :ok
  end

  # A held recalculation released by any full fold takes the walk speed that
  # fold implies, which an equipment change made meanwhile could not set.
  # It owns that publication: the effective speed (Free Cast included) the
  # previous commit implied against the released one.
  defp released_walk_speed(
         session,
         %PlayerState{stats: %{recalc_held: true}} = previous,
         %PlayerState{stats: %{recalc_held: false} = stats} = game_state
       ) do
    released = %{game_state | walk_speed: StatusManager.walk_speed_for(stats)}
    effective = StatusManager.current_walk_speed(released)
    connection_pid = Map.get(session, :connection_pid)

    if effective != StatusManager.current_walk_speed(previous) and is_pid(connection_pid),
      do: StatusSync.send_param(connection_pid, StatusParams.speed(), effective)

    released
  end

  defp released_walk_speed(_session, _previous, game_state), do: game_state

  # The full recalculation a pending landing held, now run, folded any
  # equipment change made meanwhile: publish its granted skills and maximum
  # weight, and reconcile its equipment statuses and card cleanups.
  defp sync_released_hold(
         session,
         %PlayerState{stats: %{recalc_held: true} = before},
         %PlayerState{stats: %{recalc_held: false} = now} = game_state
       ) do
    connection_pid = Map.get(session, :connection_pid)

    if is_pid(connection_pid) do
      if Stats.granted_skills(before) != Stats.granted_skills(now),
        do: MessageRouter.send_to(connection_pid, SkillListView.build(game_state))

      if Weight.max_weight(before) != Weight.max_weight(now),
        do:
          StatusSync.send_params(connection_pid, %{
            StatusParams.max_weight() => Weight.max_weight(now)
          })
    end

    PlayerEvents.inventory_changed(game_state.character_id)
  end

  defp sync_released_hold(_session, _previous, _game_state), do: :ok

  defp lent(%PlayerState{stats: %{} = stats}, source), do: Map.get(stats, source) || %{}
  defp lent(%PlayerState{}, _source), do: %{}

  defp learned_skills(%PlayerState{stats: %{progression: %{learned_skills: learned}}}),
    do: learned

  defp learned_skills(%PlayerState{}), do: %{}
end
