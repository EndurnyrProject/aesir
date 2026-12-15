defmodule Aesir.ZoneServer.Unit.Player.Handlers.SitHandler do
  @moduledoc """
  Sit and stand requests. A committed posture change is broadcast to the area,
  actor included, as a `DamageDealt` sit/stand action; clients only change
  posture on that broadcast. Standing up ends Tension Relax and restarts the
  sitting regeneration from nothing.

  ## TaeKwon rest

  Peaceful Break and Happy Break recover only while the player holds the
  TaeKwon rest (`PlayerState.taekwon_rest?/1`). A player who knows either Break
  and sits down, with another seated Break holder within one cell, grants the
  rest to every seated Break holder within one cell of it, itself included.
  When such a player stands by request, from damage, or on leaving the map
  while seated (a warp or a logout), every player within one cell of
  it keeps its rest only while two seated Break holders are within one cell of
  that player; the others lose it. A forced stand (Tumbling, Auto Guard) and
  death leave the rest as it is, and a player who knows no Break changes no one's
  rest. Other players' rest is settled in their own sessions
  (`PlayerSession.settle_taekwon_rest/2`).
  """

  alias Aesir.Commons.Utils.ServerTick
  alias Aesir.Net.ChatNotice
  alias Aesir.Net.DamageDealt
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.ActionBlocks
  alias Aesir.ZoneServer.Unit.Player.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.StateCommit
  alias Aesir.ZoneServer.Unit.Player.Stats, as: PlayerStats
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  # e_damage_type DMG_SIT_DOWN / DMG_STAND_UP.
  @dmg_sit_down 2
  @dmg_stand_up 3

  @skill_id 223
  @status_id :sc_gangsterparadise
  @range 1

  # Peaceful Break and Happy Break, and their one-cell splash.
  @breaks [422, 423]
  @rest_range 1

  @doc "Settles a forced sit on application and stands the player when the last hold ends."
  @spec settle_events(SessionState.t(), [Interpreter.status_event()]) :: SessionState.t()
  def settle_events(state, events) do
    holds = Registry.statuses_with_flag(:force_sit)

    Enum.reduce(events, state, fn {id, event}, state ->
      if id in holds, do: settle_hold(state, id, event), else: state
    end)
  end

  defp settle_hold(%{game_state: player} = state, id, :apply) do
    if player.action_state != :sitting and PlayerState.living?(player) and
         StatusStorage.has_status?(:player, player.character_id, id) do
      stopped = MovementHandler.stop_for_action(%{state | step_action: nil})
      {:ok, idle} = PlayerState.transition_to(stopped.game_state, :idle)
      # Sitting stops a walk and an attack, not a cast already in flight.
      ready = PlayerState.clear_pickup_intent(%{idle | casting: player.casting})
      {:noreply, seated} = transition(stopped, ready, :sitting, :settle_rest)
      seated
    else
      state
    end
  end

  defp settle_hold(%{game_state: player} = state, _id, :removed) do
    if Interpreter.has_active_flag?(:player, player.character_id, :force_sit),
      do: state,
      else: stand_and_settle(state)
  end

  def handle_sit(%{game_state: game_state} = state) do
    if Interpreter.can_sit?(game_state.character_id),
      do: transition(state, game_state, :sitting, :settle_rest),
      else: {:noreply, state}
  end

  def handle_stand(%{game_state: game_state} = state) do
    if Interpreter.can_stand?(game_state.character_id),
      do: transition(state, game_state, :idle, :settle_rest),
      else: {:noreply, state}
  end

  @doc "Handles a client's sit request, rejecting an otherwise valid change if blocked."
  @spec handle_sit_request(SessionState.t()) :: {:noreply, SessionState.t()}
  def handle_sit_request(%{game_state: %{action_state: :sitting}} = state),
    do: refresh_posture(state)

  def handle_sit_request(%{game_state: player} = state) do
    cond do
      not is_nil(player.casting) or not Interpreter.can_sit?(player.character_id) ->
        {:noreply, state}

      blocked_transition?(player, :sitting) ->
        refuse_posture(state)

      true ->
        __MODULE__.handle_sit(state)
    end
  end

  @doc "Handles a client's stand request, rejecting an otherwise valid change if blocked."
  @spec handle_stand_request(SessionState.t()) :: {:noreply, SessionState.t()}
  def handle_stand_request(%{game_state: %{action_state: :sitting} = player} = state) do
    cond do
      not Interpreter.can_stand?(player.character_id) -> {:noreply, state}
      blocked_transition?(player, :idle) -> refuse_posture(state)
      true -> __MODULE__.handle_stand(state)
    end
  end

  def handle_stand_request(state), do: refresh_posture(state)

  defp blocked_transition?(player, posture) do
    match?({:ok, _}, PlayerState.transition_to(player, posture)) and
      ActionBlocks.blocked?(player, :sit_stand)
  end

  defp refresh_posture(%{game_state: player} = state) do
    broadcast_posture(player)
    {:noreply, state}
  end

  defp refuse_posture(state) do
    MessageRouter.send_to(state.connection_pid, %ChatNotice{
      kind: :INFO,
      text: "This action is currently blocked."
    })

    {:noreply, state}
  end

  @doc """
  Stands a seated player up whatever keeps it seated, as Guard's block does.
  A player not sitting is left as it is. The TaeKwon rest is not settled.
  """
  @spec handle_force_stand(SessionState.t()) :: {:noreply, SessionState.t()}
  def handle_force_stand(%{game_state: %{action_state: :sitting} = game_state} = state),
    do: transition(state, game_state, :idle, :keep_rest)

  def handle_force_stand(state), do: {:noreply, state}

  @doc """
  Stands a seated player up as it leaves its map (a warp or a logout), from the
  cell it leaves, settling the TaeKwon rest as a stand request does. A player
  not sitting is left as it is.
  """
  @spec stand_for_removal(SessionState.t()) :: SessionState.t()
  def stand_for_removal(state), do: stand_and_settle(state)

  @doc "Forces a seated player to stand and settles nearby sitting bonuses."
  @spec stand_and_settle(SessionState.t()) :: SessionState.t()
  def stand_and_settle(%{game_state: %{action_state: :sitting} = game_state} = state) do
    {:noreply, state} = transition(state, game_state, :idle, :settle_rest)
    state
  end

  def stand_and_settle(state), do: state

  @doc """
  Applies a neighbor's settlement of this player's TaeKwon rest. A grant holds
  only while the player is still seated and knows a Break; an end always holds.
  """
  @spec handle_rest(:grant | :end, SessionState.t()) :: {:noreply, SessionState.t()}
  def handle_rest(:grant, %{game_state: game_state} = state) do
    if seated_breaker?(game_state),
      do: {:noreply, put_rest(state, true)},
      else: {:noreply, state}
  end

  def handle_rest(:end, state), do: {:noreply, put_rest(state, false)}

  defp transition(state, game_state, action_state, rest) do
    case PlayerState.transition_to(game_state, action_state) do
      {:ok, updated_game_state} ->
        state = state |> StateCommit.commit(updated_game_state) |> stood_up(action_state)
        broadcast_posture(updated_game_state)
        synchronize_gangster_paradise(updated_game_state)
        {:noreply, settle_rest(state, rest)}

      {:error, :invalid_transition} ->
        {:noreply, state}
    end
  end

  defp stood_up(%{game_state: %{character_id: id}, regen_timing: timing} = state, :idle) do
    :ok = Interpreter.remove_status(:player, id, :sc_tensionrelax, owner_refresh: :notify)
    %{state | regen_timing: %{timing | sitting_hp_acc: 0, sitting_sp_acc: 0}}
  end

  defp stood_up(state, _sitting), do: state

  defp broadcast_posture(%{character_id: id, map_name: map_name, x: x, y: y} = game_state) do
    type = if game_state.action_state == :sitting, do: @dmg_sit_down, else: @dmg_stand_up

    packet = %DamageDealt{
      src_id: id,
      target_id: 0,
      server_tick: ServerTick.now(),
      div: 0,
      type: type
    }

    Broadcast.to_in_range(map_name, x, y, Config.view_range(), packet)
  end

  defp synchronize_gangster_paradise(%{map_name: map_name, x: x, y: y}) do
    player_ids = SpatialIndex.get_players_in_range(map_name, x, y, @range)

    participants =
      player_ids
      |> Enum.flat_map(&player/1)
      |> Enum.filter(&gangster_sitting?/1)

    Enum.each(
      player_ids,
      &Interpreter.remove_status(:player, &1, @status_id, owner_refresh: :defer)
    )

    if length(participants) > 1 do
      Enum.each(participants, fn %{character_id: character_id} ->
        :ok = Interpreter.apply_status(:player, character_id, @status_id)
      end)
    end
  end

  defp player(character_id) do
    case UnitRegistry.get_unit(:player, character_id) do
      {:ok, {_module, player, _pid}} -> [player]
      {:error, :not_found} -> []
    end
  end

  defp gangster_sitting?(%{action_state: :sitting, stats: stats}) when is_map(stats),
    do: PlayerStats.skill_level(stats, @skill_id) > 0

  defp gangster_sitting?(_player), do: false

  defp settle_rest(state, :keep_rest), do: state

  defp settle_rest(%{game_state: player} = state, :settle_rest) do
    cond do
      not breaker?(player) -> state
      player.action_state == :sitting -> sit_in(state, player)
      true -> sit_out(state, player)
    end
  end

  defp sit_in(state, player) do
    seated = player |> nearby(player.x, player.y) |> Enum.filter(&seated_breaker?(elem(&1, 0)))

    if length(seated) > 1,
      do: Enum.reduce(seated, state, &settle_neighbor(&2, &1, :grant)),
      else: state
  end

  defp sit_out(state, player) do
    player
    |> nearby(player.x, player.y)
    |> Enum.reduce(state, fn {neighbor, _pid} = entry, state ->
      if seated_breakers(state.game_state, neighbor) > 1,
        do: state,
        else: settle_neighbor(state, entry, :end)
    end)
  end

  defp seated_breakers(player, %PlayerState{x: x, y: y}) do
    player |> nearby(x, y) |> Enum.count(&seated_breaker?(elem(&1, 0)))
  end

  # The players within the rest range of a cell on the player's map, the player
  # itself from its own state, the others from their registry snapshots.
  defp nearby(%PlayerState{character_id: own_id, map_name: map_name} = player, x, y) do
    map_name
    |> SpatialIndex.get_players_in_range(x, y, @rest_range)
    |> Enum.flat_map(fn
      ^own_id -> [{player, :own}]
      id -> registered(id)
    end)
  end

  defp registered(id) do
    case UnitRegistry.get_unit(:player, id) do
      {:ok, {_module, %PlayerState{} = player, pid}} when is_pid(pid) -> [{player, pid}]
      _missing -> []
    end
  end

  defp settle_neighbor(state, {_player, :own}, change), do: put_rest(state, change == :grant)

  defp settle_neighbor(state, {_player, pid}, change) do
    :ok = PlayerSession.settle_taekwon_rest(pid, change)
    state
  end

  defp put_rest(%{game_state: %{taekwon_rest: rest?}} = state, rest?), do: state

  defp put_rest(state, rest?),
    do: StateCommit.commit(state, %{state.game_state | taekwon_rest: rest?})

  defp seated_breaker?(%PlayerState{action_state: :sitting} = player), do: breaker?(player)
  defp seated_breaker?(_player), do: false

  defp breaker?(%PlayerState{stats: stats}) when is_map(stats),
    do: Enum.any?(@breaks, &(PlayerStats.skill_level(stats, &1) > 0))

  defp breaker?(_player), do: false
end
