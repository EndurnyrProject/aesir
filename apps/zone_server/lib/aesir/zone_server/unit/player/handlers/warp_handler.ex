defmodule Aesir.ZoneServer.Unit.Player.Handlers.WarpHandler do
  @moduledoc """
  Relocates a player to another cell or map, whichever zone node runs it.

  A warp tears the player down on its current map (vanish to observers, drop it
  from the spatial index), swaps `PlayerState` to the destination, and tells the
  client to load the new map via `MapMove`. For a map another node runs, the
  client is sent to that node instead and the session there takes the player over
  (`Handoff`). The player re-enters the world when the client re-acks
  `MapLoaded`, which re-runs the normal spawn flow on the destination map (see
  `MapLoadHandler.handle_map_loaded/1`).

  `leave_current_map/2` is the shared teardown also used by the disconnect path.
  """
  import Aesir.ZoneServer.Unit.Player.Handoff, only: [redirected?: 1]

  require Logger

  alias Aesir.Net.MapMove
  alias Aesir.Net.UnitDespawn
  alias Aesir.ZoneServer.Constants.DespawnReason
  alias Aesir.ZoneServer.Guild.Storage.Lock
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.Destination
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Mmo.Skill.Ground.Trigger
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager, as: SkillUnitManager
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Basilica
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Knowledge
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.Woe.CastleStore
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.CommandHandler, as: HomunculusCommandHandler
  alias Aesir.ZoneServer.Unit.Lifecycle
  alias Aesir.ZoneServer.Unit.Movement
  alias Aesir.ZoneServer.Unit.Pet.Handlers.LifecycleHandler, as: PetLifecycleHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.EquipmentHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.GuildStorageHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.HealthHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.ScriptEffectHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SitHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillMenuHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillTextInputHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SocialHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.TouchHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.TradeHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.VendingHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.WaitingRoomHandler
  alias Aesir.ZoneServer.Unit.Player.Handoff
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.StateCommit
  alias Aesir.ZoneServer.Unit.SpatialIndex

  @type session_state :: %{
          required(:game_state) => PlayerState.t(),
          required(:connection_pid) => pid(),
          optional(atom()) => any()
        }

  @doc """
  Warps the player to `(dest_map, dest_x, dest_y)`.

  The node running the destination map answers where the player lands, a
  blocked cell giving way to a walkable one near it, and which of the rules a
  departure applies hold there (`Destination.describe/4`). The departure reads
  nothing else of the destination; `finish_arrival/1` then runs the steps that
  do, on the node that runs the map.

  Returns `{:ok, new_state}` with the player relocated and its client told: a
  `MapMove`, or the redirect of `Handoff.begin/1` to the node running the map.
  `{:error, :map_not_found, state}` when the destination map itself does not exist and
  `{:error, :map_unavailable, state}` when no node runs it, or the player cannot get a
  ticket to the one that does, return the session at the original position,
  with everything a departure would have ended. An open storage
  window is force-closed only on a cross-map warp (design "Storage window
  lifecycle": it stays open across same-map movement); a same-map warp (e.g.
  `AL_TELEPORT` level 1) leaves it untouched.

  Party and guild invites and an alliance request still waiting for an answer
  are refused by either kind of warp (`SocialHandler.refuse_pending/1`).

  A valid map triggers configured restart recovery before destination and ticket checks.
  A failure after that point retains the new vitals. A player a forced sit holds arrives seated. An open vending shop moves with the player, unless the
  destination is another `novending` map or a `novending` cell, which closes it
  (`VendingHandler.reconcile_relocation/3`).

  Item scripts supply only partial session state, so that path releases a guild
  claim using the current `guild_id` and `self()`. If a guild change overtakes
  the prior guild's queued update, the old claim can briefly outlive membership.
  Transfers reject a claimed/current guild mismatch and force-close the window;
  an otherwise stranded anchored claim is released when the session ends.

  A player on the way to another node warps after it arrived there; until then
  only the destination's existence is checked.
  """
  @spec warp(session_state(), String.t(), non_neg_integer(), non_neg_integer()) ::
          {:ok, session_state()}
          | {:error, :map_not_found | :map_unavailable | :warp_restricted, session_state()}
  def warp(state, dest_map, x, y) when redirected?(state) do
    dest_map = normalize_map(dest_map)

    case fetch_map(dest_map) do
      :ok -> {:ok, Handoff.defer_warp(state, {:movement, {:warp, dest_map, x, y}})}
      {:error, reason} -> {:error, reason, state}
    end
  end

  def warp(state, dest_map, x, y), do: move(state, normalize_map(dest_map), x, y, 0)

  @doc "Move a recalled player with the respawn departure effect."
  @spec recall(session_state(), String.t(), integer(), integer()) ::
          {:ok, session_state()} | {:error, atom(), session_state()}
  def recall(state, map, x, y),
    do: move(state, normalize_map(map), x, y, 0, DespawnReason.respawn())

  defp move(state, map, x, y, fee, reason \\ DespawnReason.teleport()) do
    case fetch_map(map) do
      :ok -> depart(HealthHandler.restart_for_warp(state), map, x, y, fee, reason)
      {:error, reason} -> {:error, reason, state}
    end
  end

  defp allow_departure(%{map_name: map}, map), do: :ok

  defp allow_departure(player, _map) do
    if StatusInterpreter.has_active_flag?(:player, player.character_id, :no_warp),
      do: {:error, :warp_restricted},
      else: :ok
  end

  defp depart(%{game_state: game_state} = state, dest_map, x, y, fee, reason) do
    same_map? = dest_map == game_state.map_name

    with :ok <- allow_departure(game_state, dest_map),
         {:ok, destination} <- fetch_destination(state, dest_map, x, y),
         {:ok, state} <- take_ticket(state, destination) do
      state = charge_fee(state, fee)
      %Destination{x: fx, y: fy, node: node} = destination
      here? = node == node()
      state = TradeHandler.cancel_if_trading(state, :cancelled)
      state = state |> SkillTextInputHandler.clear() |> SkillHandler.cancel_deferred()
      game_state = WaitingRoomHandler.leave_if_in_room(state.game_state)
      state = %{state | game_state: game_state}
      state = HomunculusCommandHandler.detach_for_warp(state, same_map?)
      state = PetLifecycleHandler.detach_for_warp(state, {dest_map, fx, fy})
      state = close_storage_on_cross_map(state, same_map?)
      state = reconcile_vending(state, destination)
      state = SocialHandler.refuse_pending(state)
      state = SitHandler.stand_for_removal(state)
      state = if same_map?, do: state, else: prepare_map_departure(state)
      game_state = state.game_state
      TouchHandler.leave_all(game_state)
      leave_current_map(game_state, reason)
      Broadcast.unsubscribe_mob_despawns(game_state.map_name)
      if here?, do: Broadcast.subscribe_mob_despawns(dest_map)

      new_game_state =
        game_state
        |> PlayerState.relocate(dest_map, fx, fy)
        |> keep_posture(game_state)
        |> Map.put(:pending_map_load, pending_after_warp(game_state.pending_map_load))

      state =
        state
        |> StateCommit.commit(new_game_state)
        |> SkillMenuHandler.clear()
        |> Map.merge(%{
          work_in_progress: false,
          npc_shop: nil,
          castle_regen_map: castle_regen_map(state, destination, same_map?)
        })

      if same_map?, do: StatusInterpreter.remove_on_map_change(:player, game_state.character_id)

      unless same_map? do
        Lifecycle.publish_transition(
          :player,
          game_state.character_id,
          game_state.map_name,
          dest_map
        )
      end

      unless destination.endure_allowed? do
        StatusInterpreter.remove_status(:player, game_state.character_id, :sc_endure)
      end

      state = if here?, do: finish_arrival(state), else: state
      state = send_map_move(state, dest_map, fx, fy)

      Logger.debug(
        "Player #{game_state.character_id} warping #{game_state.map_name} -> #{dest_map} (#{fx}, #{fy})"
      )

      {:ok, state}
    else
      {:error, reason} -> {:error, reason, state}
    end
  end

  @doc """
  Runs the steps of a warp that belong to the map the player now stands on: the
  castle regeneration bonus, the sanctuary cell check and the stat
  recalculation. The map must run on this node; its state is read live.

  The departure is already done and is not repeated. The bonus it settled stays
  when the castle is not the player's guild's here.
  """
  @spec finish_arrival(SessionState.t()) :: SessionState.t()
  def finish_arrival(%{game_state: %{map_name: map, guild_id: guild_id} = game_state} = state) do
    state =
      if CastleStore.owned_by_guild?(map, guild_id),
        do: Map.put(state, :castle_regen_map, map),
        else: state

    Basilica.sync_cell_status(game_state)
    :ok = PlayerSession.recalculate_stats(self(), false)
    state
  end

  defp prepare_map_departure(%{game_state: game_state} = state) do
    StatusInterpreter.remove_on_map_change(:player, game_state.character_id)
    Knowledge.warp(game_state.character_id)

    case EquipmentHandler.recheck_requirements(state) do
      {:ok, checked} ->
        checked

      {:error, reason} ->
        Logger.warning(
          "Warp equipment recheck failed for #{game_state.character_id}: #{inspect(reason)}"
        )

        state
    end
  end

  defp send_map_move(%{map_move_hold: hold} = state, _map, _x, _y)
       when hold in [:holding, :pending],
       do: %{state | map_move_hold: :pending}

  defp send_map_move(%{handoff: %Handoff{}} = state, _map, _x, _y),
    do: %{Handoff.begin(state) | swing_landing: nil}

  defp send_map_move(%{connection_pid: connection_pid} = state, map, x, y) do
    MessageRouter.send_to(connection_pid, %MapMove{map_name: map, x: x, y: y})
    Map.put(state, :swing_landing, nil)
  end

  @doc """
  Runs `fun` with the `MapMove` of every warp inside it held back, then, if
  one warped, sends a single `MapMove` for the cell the player stands on when
  `fun` returns. A warp followed by a push in the same step (a counter
  Teleport, then the Cicada push) so tells the loading client the pushed cell:
  it only applies a position correction once it is back on the map. The redirect
  to another node is held the same way: the session there enters the player at
  the pushed cell. Only the swing that caused that warp may continue moving the
  detached player.
  """
  @spec holding_map_move(SessionState.t(), reference() | nil, (SessionState.t() ->
                                                                 SessionState.t())) ::
          SessionState.t()
  def holding_map_move(%SessionState{map_move_hold: nil} = state, swing, fun) do
    before = state.game_state
    state = fun.(%{state | map_move_hold: :holding})
    player = state.game_state

    case {state.map_move_hold, state.swing_landing} do
      {:pending, _previous} ->
        %PlayerState{map_name: map, x: x, y: y} = state.game_state
        state = send_map_move(%{state | map_move_hold: nil}, map, x, y)

        landing =
          if swing, do: %{swing: swing, epoch: player.deferred_epoch, correction: nil}

        %{state | swing_landing: landing}

      {:holding, %{swing: ^swing} = landing}
      when not is_nil(player.pending_map_load) and (player.x != before.x or player.y != before.y) ->
        landing = %{landing | correction: {player.map_name, player.x, player.y}}
        %{state | map_move_hold: nil, swing_landing: landing}

      {:holding, _no_detached_push} ->
        %{state | map_move_hold: nil}
    end
  end

  # The guild castle regeneration bonus: granted on landing in a castle the
  # player's guild owns, kept on a same-map warp, lost on any other map.
  defp castle_regen_map(_state, %Destination{castle_regen?: true, map: map}, _same_map?), do: map
  defp castle_regen_map(state, _destination, true), do: Map.get(state, :castle_regen_map)
  defp castle_regen_map(_state, _destination, false), do: nil

  # An open shop follows its vendor unless the destination forbids vending.
  defp reconcile_vending(%{game_state: game_state} = state, %Destination{} = destination) do
    if PlayerState.vending?(game_state),
      do: VendingHandler.reconcile_relocation(state, destination.map, destination.vending),
      else: state
  end

  @doc """
  GenServer-native entry point for the session's `{:movement, {:warp, ...}}` cast.

  Wraps `warp/4`, returning `{:noreply, new_state}` on success. On
  `{:error, reason, state}` it logs the failure and returns `{:noreply, state}`
  unchanged, so a bad destination never crashes or stalls the session.
  """
  @spec handle_warp(String.t(), non_neg_integer(), non_neg_integer(), session_state()) ::
          {:noreply, session_state()}
  def handle_warp(dest_map, x, y, %{game_state: game_state} = state) do
    case warp(state, dest_map, x, y) do
      {:ok, new_state} ->
        {:noreply, new_state}

      {:error, reason, state} ->
        Logger.warning(
          "Warp failed for #{game_state.character_id} to #{dest_map} (#{x}, #{y}): #{inspect(reason)}"
        )

        {:noreply, state}
    end
  end

  @doc """
  Conditionally ejects a castle outsider to this session's current save point.

  Current session and castle state are authoritative: a request from another
  map or a later castle epoch is ignored, and so is a member of the owning
  guild. With no owner, every player is an outsider.
  """
  @spec handle_castle_ejection(
          non_neg_integer(),
          String.t(),
          non_neg_integer(),
          SessionState.t()
        ) :: {:noreply, SessionState.t()}
  def handle_castle_ejection(castle_id, source_map, capture_epoch, state) do
    game_state = state.game_state
    castle_state = CastleStore.get(castle_id)

    if game_state.map_name == source_map and castle_state.epoch == capture_epoch and
         CastleStore.outsider?(game_state.guild_id, castle_state.owner_guild_id) do
      handle_warp(game_state.save_map, game_state.save_x, game_state.save_y, state)
    else
      {:noreply, state}
    end
  end

  @doc """
  Warps this player after collecting an entry fee — the `warpwaitingpc` path.

  Resolves `dest` (a map name, `:random` for a random cell on the current map,
  or `:save_point` for the save point), debits `zeny` when the player can
  afford it, then warps. A player who cannot pay is left in place, matching the
  reference behavior of stopping at the first unaffordable member.
  """
  @spec handle_warp_with_fee(
          String.t() | :random | :save_point,
          integer(),
          integer(),
          non_neg_integer(),
          session_state()
        ) :: {:noreply, session_state()}
  def handle_warp_with_fee(dest, x, y, zeny, %{game_state: game_state} = state) do
    case resolve_destination(dest, x, y, game_state) do
      {:ok, map, fx, fy} ->
        cond do
          zeny == 0 ->
            handle_warp(map, fx, fy, state)

          game_state.zeny < zeny ->
            {:noreply, state}

          true ->
            paid_warp(state, map, fx, fy, zeny)
        end

      {:error, reason} ->
        Logger.warning("warp_with_fee failed for #{game_state.character_id}: #{inspect(reason)}")
        {:noreply, state}
    end
  end

  defp paid_warp(state, map, x, y, zeny) when redirected?(state),
    do: {:noreply, Handoff.defer_warp(state, {:movement, {:warp_with_fee, map, x, y, zeny}})}

  defp paid_warp(state, map, x, y, zeny) do
    case move(state, normalize_map(map), x, y, zeny) do
      {:ok, updated} -> {:noreply, updated}
      {:error, _, updated} -> {:noreply, updated}
    end
  end

  defp charge_fee(state, 0), do: state

  defp charge_fee(state, fee) do
    {_reply, paid} = ScriptEffectHandler.apply_op({:pay_zeny, fee}, state)
    paid
  end

  defp resolve_destination(:random, _x, _y, game_state) do
    case Cell.random_traversable(game_state.map_name) do
      {:ok, {x, y}} -> {:ok, game_state.map_name, x, y}
      {:error, reason} -> {:error, reason}
    end
  end

  defp resolve_destination(:save_point, _x, _y, game_state) do
    {:ok, game_state.save_map, game_state.save_x, game_state.save_y}
  end

  defp resolve_destination(map, x, y, _game_state) do
    case fetch_map(map) do
      :ok -> {:ok, map, x, y}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Drops the player from its current map: vanishes it for every observer with the
  given despawn `reason`, runs the leave events of the ground fields on its
  cell, removes it from the spatial index and clears its unsent movement and its
  visibility pairs.
  Shared by the warp and disconnect paths.
  """
  @spec leave_current_map(PlayerState.t(), non_neg_integer()) :: :ok
  def leave_current_map(%PlayerState{character_id: char_id, map_name: map_name}, reason) do
    vanish = %UnitDespawn{gid: char_id, reason: reason}

    char_id
    |> SpatialIndex.get_visible_players()
    |> Broadcast.to_players(vanish, exclude_id: char_id)

    Trigger.on_removed({:player, char_id})
    SpatialIndex.remove_player(char_id)
    Movement.clear_dirty(map_name, :player, char_id)
    SpatialIndex.clear_visibility(char_id)
    :ok = SkillUnitManager.clear_observer(char_id)
    :ok
  end

  @spec close_storage_on_cross_map(session_state(), boolean()) :: session_state()
  defp close_storage_on_cross_map(state, true), do: state

  defp close_storage_on_cross_map(%SessionState{} = state, false) do
    state = GuildStorageHandler.force_close(state)
    %{state | game_state: %{state.game_state | storage: nil}}
  end

  defp close_storage_on_cross_map(
         %{game_state: %PlayerState{} = game_state} = state,
         false
       ) do
    :ok = Lock.release(game_state.guild_id, self())
    %{state | game_state: %{game_state | storage: nil, guild_storage: nil}}
  end

  defp fetch_map(map_name) do
    case MapCache.get(map_name) do
      {:ok, _map_data} -> :ok
      {:error, :not_found} -> {:error, :map_not_found}
    end
  end

  # A held warp took the player to a map of another node: every read of it goes there.
  defp fetch_destination(%{handoff: %Handoff{}} = state, map, x, y),
    do: ask_owner(state.game_state, map, x, y)

  # The player's own map is read here without asking the cluster where it runs.
  defp fetch_destination(%{game_state: %{map_name: map, guild_id: guild_id}}, map, x, y),
    do: Destination.describe(map, x, y, guild_id)

  defp fetch_destination(%{game_state: game_state}, map, x, y),
    do: ask_owner(game_state, map, x, y)

  defp ask_owner(%{guild_id: guild_id}, map, x, y) do
    args = [map, x, y, guild_id]

    with {:ok, described} <-
           Owner.call(map, Destination, :describe, args, kind: :read, timeout: 1_000),
         do: described
  end

  # The ticket comes before the departure, which cannot be undone. A warp that
  # replaces a held one replaces its ticket, or drops it to stay on this node.
  defp take_ticket(state, %Destination{node: node, map: map}) when node != node(),
    do: Handoff.prepare(state, node, map)

  defp take_ticket(%{handoff: %Handoff{}} = state, _destination),
    do: {:ok, %{Handoff.abandon(state) | handoff: nil}}

  defp take_ticket(state, _destination), do: {:ok, state}

  # A player warped before its first map load is still logging in: the next
  # load runs the full initial entry, only at the new cell.
  defp pending_after_warp(:login), do: :login
  defp pending_after_warp(_pending), do: :warp

  # The departure stood up every seated player but one a forced sit holds.
  defp keep_posture(relocated, %{action_state: :sitting}),
    do: %{relocated | action_state: :sitting}

  defp keep_posture(relocated, original) do
    if PlayerState.corpse?(original), do: %{relocated | action_state: :dead}, else: relocated
  end

  # Player map names are canonically stored without the ".gat" suffix (matching
  # the map cache / coordinator keys); save points and other rAthena-sourced
  # names may still carry it.
  defp normalize_map(map_name), do: String.replace_suffix(map_name, ".gat", "")
end
