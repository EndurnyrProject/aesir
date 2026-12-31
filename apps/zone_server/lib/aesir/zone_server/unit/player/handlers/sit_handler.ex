defmodule Aesir.ZoneServer.Unit.Player.Handlers.SitHandler do
  @moduledoc """
  Sit and stand requests. A committed posture change is broadcast to the area,
  actor included, as a `DamageDealt` sit/stand action. A client the player comes
  into view of later reads its posture from the `UnitSpawn` (`SpawnView`), and a
  player entering a map seated is told so itself (`show_own_sit/1`). Standing up
  ends Tension Relax and restarts the sitting regeneration from nothing.

  ## Sitting bonuses

  Peaceful Break and Happy Break recover only while the player holds the
  TaeKwon rest (`PlayerState.taekwon_rest?/1`), and Slyness keeps monsters away
  only while the player holds its protection, a status. Both are settled alike.
  A player who knows a Break (for the rest) or Slyness (for the protection)
  and sits down, with another seated holder within one cell, grants the bonus
  to every seated holder within one cell of it, itself included. When such a
  player stands by request, from damage, or on leaving the map (a warp or a
  logout, unless a forced sit holds it), every player within one cell of it
  keeps the bonus only while two seated holders are within one cell of that
  player; the others lose it. For a player who knows both, a holder of either
  counts for both.

  A forced stand (Tumbling, Auto Guard) and death leave the bonuses as they
  are, and a player who knows none of the skills changes no one's. A player who
  has not entered the map yet is not on it: it settles the players around its
  cell but is not counted and neither gains nor loses a bonus. Other players'
  rest is settled in their own sessions (`PlayerSession.settle_taekwon_rest/2`).
  """

  alias Aesir.Commons.Utils.ServerTick
  alias Aesir.Net.ChatNotice
  alias Aesir.Net.DamageDealt
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Map.Owner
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

  # Slyness, Peaceful Break and Happy Break, with their one-cell splash.
  @bonus_skills [protection: 223, rest: 422, rest: 423]
  @bonus_range 1

  @typedoc "What sitting by another holder of its skill gives."
  @type bonus :: :protection | :rest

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

  defp settle_hold(state, _id, :removed), do: stand_unless_held(state)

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

  @doc """
  Tells the client of a player entering a map seated that it sits: its own spawn
  is never sent to it, and a sit at login or while the map was loading went to an
  area it was not in yet. Nothing is sent for a player who does not sit.
  """
  @spec show_own_sit(SessionState.t()) :: :ok
  def show_own_sit(%{game_state: %{action_state: :sitting} = player} = state),
    do: MessageRouter.send_to(state.connection_pid, posture_packet(player))

  def show_own_sit(_state), do: :ok

  defp refuse_posture(state) do
    MessageRouter.send_to(state.connection_pid, %ChatNotice{
      kind: :INFO,
      text: "This action is currently blocked."
    })

    {:noreply, state}
  end

  @doc """
  Stands a seated player up whatever keeps it seated, as Guard's block does.
  A player not sitting is left as it is. The sitting bonuses are not settled.
  """
  @spec handle_force_stand(SessionState.t()) :: {:noreply, SessionState.t()}
  def handle_force_stand(%{game_state: %{action_state: :sitting} = game_state} = state),
    do: transition(state, game_state, :idle, :keep_rest)

  def handle_force_stand(state), do: {:noreply, state}

  @doc """
  Stands a seated player up as it leaves its map (a warp or a logout), from the
  cell it leaves, settling the sitting bonuses as a stand request does. A
  player not sitting, or held seated by a forced sit, is left as it is, its
  bonuses and its neighbors' included.
  """
  @spec stand_for_removal(SessionState.t()) :: SessionState.t()
  def stand_for_removal(state), do: stand_unless_held(state)

  defp stand_unless_held(%{game_state: player} = state) do
    if Interpreter.has_active_flag?(:player, player.character_id, :force_sit),
      do: state,
      else: stand_and_settle(state)
  end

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
    if game_state.action_state == :sitting and :rest in bonuses(game_state),
      do: {:noreply, put_rest(state, true)},
      else: {:noreply, state}
  end

  def handle_rest(:end, state), do: {:noreply, put_rest(state, false)}

  defp transition(state, game_state, action_state, rest) do
    case PlayerState.transition_to(game_state, action_state) do
      {:ok, updated_game_state} ->
        state = state |> StateCommit.commit(updated_game_state) |> stood_up(action_state)
        broadcast_posture(updated_game_state)
        {:noreply, settle_area(state, rest)}

      {:error, :invalid_transition} ->
        {:noreply, state}
    end
  end

  defp settle_area(state, :keep_rest), do: state

  defp settle_area(%{game_state: player} = state, :settle_rest) do
    case bonuses(player) do
      [] -> state
      bonuses -> settle_on_map(state, bonuses)
    end
  end

  defp settle_on_map(%{game_state: player} = state, bonuses) do
    args = [player, bonuses]

    case Owner.call(player.map_name, __MODULE__, :settle_neighbors, args, timeout: 1_000) do
      {:ok, :grant} -> put_rest(state, true)
      {:ok, :end} -> put_rest(state, false)
      {:ok, :unchanged} -> state
      {:error, _unavailable} -> state
    end
  end

  @doc """
  Settles `bonuses`, those `player` knows a skill of, for the players on its map
  around its cell. Returns the change of the rest for the acting session alone.
  """
  @spec settle_neighbors(PlayerState.t(), [bonus(), ...]) :: :grant | :end | :unchanged
  def settle_neighbors(%{action_state: :sitting} = player, bonuses), do: sit_in(player, bonuses)
  def settle_neighbors(player, bonuses), do: sit_out(player, bonuses)

  defp stood_up(%{game_state: %{character_id: id}, regen_timing: timing} = state, :idle) do
    :ok = Interpreter.remove_status(:player, id, :sc_tensionrelax, owner_refresh: :notify)
    %{state | regen_timing: %{timing | sitting_hp_acc: 0, sitting_sp_acc: 0}}
  end

  defp stood_up(state, _sitting), do: state

  defp broadcast_posture(%{map_name: map_name, x: x, y: y} = player),
    do: Broadcast.to_in_range(map_name, x, y, Config.view_range(), posture_packet(player))

  defp posture_packet(%{character_id: id, action_state: posture}) do
    %DamageDealt{
      src_id: id,
      target_id: 0,
      server_tick: ServerTick.now(),
      div: 0,
      type: if(posture == :sitting, do: @dmg_sit_down, else: @dmg_stand_up)
    }
  end

  defp sit_in(player, bonuses) do
    seated = seated_holders(player, player, bonuses)

    if length(seated) > 1 do
      Enum.reduce(seated, :unchanged, fn {neighbor, _pid} = entry, own ->
        known = Enum.filter(bonuses(neighbor), &(&1 in bonuses))
        settle_neighbor(entry, own, known, :grant)
      end)
    else
      :unchanged
    end
  end

  defp sit_out(player, bonuses) do
    player
    |> nearby(player)
    |> Enum.reduce(:unchanged, fn {neighbor, _pid} = entry, own ->
      if length(seated_holders(player, neighbor, bonuses)) > 1,
        do: own,
        else: settle_neighbor(entry, own, bonuses, :end)
    end)
  end

  defp seated_holders(player, center, bonuses) do
    Enum.filter(nearby(player, center), fn {neighbor, _pid} ->
      neighbor.action_state == :sitting and Enum.any?(bonuses(neighbor), &(&1 in bonuses))
    end)
  end

  # The players around `center` on the player's map, the player itself from its
  # own state, the others from their registry snapshots.
  defp nearby(%PlayerState{character_id: own_id, map_name: map_name} = player, center) do
    map_name
    |> SpatialIndex.get_players_in_range(center.x, center.y, @bonus_range)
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

  defp settle_neighbor({neighbor, pid}, own, bonuses, change) do
    if :protection in bonuses, do: settle_protection(neighbor.character_id, change)

    cond do
      :rest not in bonuses ->
        own

      pid == :own ->
        change

      true ->
        :ok = PlayerSession.settle_taekwon_rest(pid, change)
        own
    end
  end

  defp settle_protection(id, :grant),
    do: :ok = Interpreter.apply_status(:player, id, :sc_gangsterparadise)

  defp settle_protection(id, :end),
    do: Interpreter.remove_status(:player, id, :sc_gangsterparadise, owner_refresh: :defer)

  defp put_rest(%{game_state: %{taekwon_rest: rest?}} = state, rest?), do: state

  defp put_rest(state, rest?),
    do: StateCommit.commit(state, %{state.game_state | taekwon_rest: rest?})

  defp bonuses(%PlayerState{stats: stats}) when is_map(stats),
    do: for({bonus, skill} <- @bonus_skills, PlayerStats.skill_level(stats, skill) > 0, do: bonus)

  defp bonuses(_player), do: []
end
