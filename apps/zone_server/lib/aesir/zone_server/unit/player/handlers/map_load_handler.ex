defmodule Aesir.ZoneServer.Unit.Player.Handlers.MapLoadHandler do
  @moduledoc """
  Handles the client's map-loaded acknowledgement.

  On initial entry the full client sync runs (status params and zeny, inventory, cart,
  skill list), the invincibility starts, and only then does the player enter
  the map: it is indexed and the first visibility pass runs, so nothing can see
  or pick the player before its invincibility runs. After a warp the client
  already holds that data, so the player only re-enters the destination map.
  The player enters the map before the acknowledgement returns, so a request
  already queued behind it finds the player on the map. Both branches clear the
  warp cooldown, run the on-spawn touch check (the warp underfoot, else the NPC
  trigger areas), start the player's score over on a PvP map (`PvpScore`) and
  publish the player's own vending state (its open shop, or none) with request
  ID zero, its hat effects, and the looks a worn costume item changes. An ack
  from a player already on its map is ignored: nothing restarts, nothing is sent
  and the player is not spawned again.
  """

  require Logger

  alias Aesir.Commons.Metrics
  alias Aesir.Commons.StatusParams
  alias Aesir.Net.Knockback
  alias Aesir.Net.SpriteChange
  alias Aesir.Net.UnitDespawn
  alias Aesir.ZoneServer.Constants.DespawnReason
  alias Aesir.ZoneServer.Mmo.Leveling
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager, as: SkillUnitManager
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgDevil
  alias Aesir.ZoneServer.Mmo.StatPoint
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Basilica
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Knowledge
  alias Aesir.ZoneServer.Mmo.StatusEffect.StatusDisplay
  alias Aesir.ZoneServer.Mmo.Woe.CastleStore
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Npc.Warp
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.CommandHandler, as: HomunculusCommandHandler
  alias Aesir.ZoneServer.Unit.Inventory.Weight
  alias Aesir.ZoneServer.Unit.LookType
  alias Aesir.ZoneServer.Unit.Pet.Handlers.LifecycleHandler, as: PetLifecycleHandler
  alias Aesir.ZoneServer.Unit.Player.Costumes
  alias Aesir.ZoneServer.Unit.Player.Handlers.DyeHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.NavigationHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.NpcInteractionHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatsManager
  alias Aesir.ZoneServer.Unit.Player.Handlers.TouchHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.VendingHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.WarpHandler
  alias Aesir.ZoneServer.Unit.Player.HatEffects
  alias Aesir.ZoneServer.Unit.Player.InventoryView
  alias Aesir.ZoneServer.Unit.Player.Invincibility
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.PvpScore
  alias Aesir.ZoneServer.Unit.Player.QuestInfoView
  alias Aesir.ZoneServer.Unit.Player.QuestView
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.SkillListView
  alias Aesir.ZoneServer.Unit.Player.StateCommit
  alias Aesir.ZoneServer.Unit.Player.StatusSync
  alias Aesir.ZoneServer.Unit.SpatialIndex

  # Where a login ends up when its save map does not exist.
  @fallback_cell {"prontera", 273, 354}

  @doc """
  Processes the map-loaded acknowledgement (protobuf analogue of
  CZ_NOTIFY_ACTORINIT).

  A login on a `nosave` map answers the first one with the warp to the save
  point: the client loads the map it was given at character select first and
  cannot take another one before that. The next one then runs the full entry.
  """
  @spec handle_map_loaded(map()) :: {:noreply, map()} | {:stop, term(), map()}
  def handle_map_loaded(%{game_state: %{pending_map_load: nil}} = state), do: {:noreply, state}

  def handle_map_loaded(%SessionState{return_to_save_point?: true} = state) do
    %PlayerState{save_map: map, save_x: x, save_y: y} = state.game_state
    state = %{state | return_to_save_point?: false}

    case WarpHandler.warp(state, map, x, y) do
      {:ok, warped} ->
        {:noreply, warped}

      {:error, reason} ->
        Logger.error("Save map #{map} #{inspect(reason)} for #{state.game_state.character_id}")

        warp_to_fallback(state)
    end
  end

  def handle_map_loaded(%{game_state: %{pending_map_load: :warp}} = state) do
    {:noreply, state} = StatsManager.handle_recalculate_stats(state)
    game_state = state.game_state
    HatEffects.send_active(state.connection_pid, game_state)
    Costumes.send_looks(state.connection_pid, game_state)
    SgDevil.sync(state.connection_pid, game_state)

    state =
      Map.put(
        state,
        :castle_regen_map,
        landing_castle(game_state) || Map.get(state, :castle_regen_map)
      )

    Logger.debug("Player #{game_state.character_id} finished loading warp destination map")

    visible_skill_units = send_skill_unit_snapshot(game_state)

    state = %{
      state
      | game_state: %{
          PlayerState.clear_warp_cooldown(game_state)
          | pending_map_load: nil,
            visible_skill_units: visible_skill_units
        }
    }

    state =
      state
      |> spawn_touch()
      |> VendingHandler.publish_owner_snapshot()
      |> Invincibility.start_on_map_load()
      |> PvpScore.start()
      |> DyeHandler.reconcile()

    resend_view_palette(state)

    state |> NavigationHandler.on_map_loaded() |> reenter_map()
  end

  def handle_map_loaded(%{connection_pid: connection_pid} = state) do
    Knowledge.login(state.game_state)
    {:noreply, state} = StatsManager.handle_recalculate_stats(state)
    game_state = state.game_state
    state = Map.put(state, :castle_regen_map, landing_castle(game_state))

    Logger.debug("Player #{game_state.character_id} finished loading map (LoadEndAck)")

    StatusSync.send_params(connection_pid, %{
      StatusParams.weight() => Weight.current_weight(game_state.inventory),
      StatusParams.max_weight() => Weight.max_weight(game_state.stats),
      StatusParams.zeny() => game_state.zeny
    })

    StatusSync.send_params(connection_pid, %{
      StatusParams.next_base_exp() => Leveling.next_base_exp(game_state.stats.progression),
      StatusParams.next_job_exp() => Leveling.next_job_exp(game_state.stats.progression),
      StatusParams.skill_point() => game_state.stats.progression.skill_point
    })

    base_stats = game_state.stats.base_stats
    job_id = game_state.stats.progression.job_id

    StatusSync.send_params(connection_pid, %{
      StatusParams.status_point() => game_state.stats.progression.status_point,
      StatusParams.ustr() => StatPoint.next_cost(base_stats.str, job_id),
      StatusParams.uagi() => StatPoint.next_cost(base_stats.agi, job_id),
      StatusParams.uvit() => StatPoint.next_cost(base_stats.vit, job_id),
      StatusParams.uint() => StatPoint.next_cost(base_stats.int, job_id),
      StatusParams.udex() => StatPoint.next_cost(base_stats.dex, job_id),
      StatusParams.uluk() => StatPoint.next_cost(base_stats.luk, job_id)
    })

    StatusSync.send_stat_updates(connection_pid, game_state.stats)
    MessageRouter.send_to(connection_pid, InventoryView.inventory_list(game_state.inventory))
    MessageRouter.send_to(connection_pid, QuestView.quest_list(game_state.quest_log))
    maybe_send_cart_info(connection_pid, game_state)
    send_own_status_sync(connection_pid, game_state.character_id)
    HatEffects.send_active(connection_pid, game_state)
    Costumes.send_looks(connection_pid, game_state)
    SgDevil.sync(connection_pid, game_state)
    Costumes.send_setting(connection_pid, game_state)

    skill_list = SkillListView.build(game_state)
    MessageRouter.send_to(connection_pid, skill_list)

    visible_skill_units = send_skill_unit_snapshot(game_state)

    state = %{
      state
      | game_state: %{
          PlayerState.clear_warp_cooldown(game_state)
          | pending_map_load: nil,
            visible_skill_units: visible_skill_units
        }
    }

    state
    |> spawn_touch()
    |> VendingHandler.publish_owner_snapshot()
    |> Invincibility.start_on_map_load()
    |> PvpScore.start()
    |> enter_map()
    |> tap(fn
      {:noreply, %{game_state: %{pending_map_load: nil}}}
      when game_state.pending_map_load == :login ->
        Metrics.entry(:world_entry, :success)

      _ ->
        :ok
    end)
  end

  # The player enters the map last, with the invincibility already published.
  # The spawn-cell warp and the invincibility's deferred arrival (sent when the
  # map sets no time) are queued messages, so they run after it.
  defp enter_map(%{game_state: game_state} = state) do
    state = index(state, dead_without_hp(game_state))
    Basilica.sync_cell_status(game_state)
    QuestInfoView.request_refresh()

    case HomunculusCommandHandler.spawned(state) do
      {:noreply, state} ->
        visible = MovementHandler.handle_visibility_update(state.game_state)
        show_corpse(visible)
        :ok = PlayerSession.start_upkeep_ticks()

        {:noreply,
         state
         |> StateCommit.commit(visible)
         |> PetLifecycleHandler.spawned_after_map_load()}

      {:stop, _reason, _state} = stop ->
        stop
    end
  end

  # A character saved at 0 HP, by a session cut off while its player died, is
  # dead: it lies where it was and can ask to respawn.
  defp dead_without_hp(%{stats: %{current_state: %{hp: 0}}} = game_state) do
    {:ok, dead} = PlayerState.transition_to(game_state, :dead)
    dead
  end

  defp dead_without_hp(game_state), do: game_state

  defp show_corpse(%{action_state: :dead, character_id: id} = game_state) do
    Broadcast.to_visible_players(game_state, %UnitDespawn{gid: id, reason: DespawnReason.died()})
  end

  defp show_corpse(_game_state), do: :ok

  # Re-entry on the destination map leaves the upkeep ticks alone: they run
  # since the initial entry and must not stack.
  defp reenter_map(%{game_state: game_state} = state) do
    state = index(state, game_state)
    state = StateCommit.commit(state, MovementHandler.handle_visibility_update(state.game_state))
    QuestInfoView.request_refresh()

    state
    |> PetLifecycleHandler.spawned_after_map_load()
    |> HomunculusCommandHandler.entered_after_warp()
  end

  # The full state is published before visibility runs so players the entrant
  # comes into view of can read it to build its spawn packet.
  defp index(state, game_state) do
    SpatialIndex.add_player(
      game_state.character_id,
      game_state.x,
      game_state.y,
      game_state.map_name
    )

    StateCommit.commit(state, game_state)
  end

  defp correct_warp_cell(%{swing_landing: landing, game_state: player} = state, landing) do
    if is_nil(player.pending_map_load) and
         {player.map_name, player.x, player.y} == landing.correction do
      MessageRouter.send_to(state.connection_pid, %Knockback{
        unit_id: player.character_id,
        dst_x: player.x,
        dst_y: player.y
      })
    end

    %{state | swing_landing: nil}
  end

  defp correct_warp_cell(state, _superseded), do: state

  # The owner never receives its own spawn, so a palette a status hid before the
  # warp is sent to it again.
  defp resend_view_palette(%{game_state: %{clothes_color: color, view_clothes_color: color}}),
    do: :ok

  defp resend_view_palette(%{game_state: game_state, connection_pid: connection_pid}) do
    MessageRouter.send_to(connection_pid, %SpriteChange{
      gid: game_state.character_id,
      type: LookType.clothes_color(),
      val: game_state.view_clothes_color
    })
  end

  # On-spawn touch check: the warp whose area holds the spawn cell fires,
  # else the cell's NPC trigger areas are scanned. Runs on both branches of
  # `handle_map_loaded/1`, after the warp cooldown is cleared so a warp that
  # triggered this load cycle cannot suppress the on-spawn fire. The player
  # enters the map before the acknowledgement returns, so a touched script's
  # first session call finds the player on the map.
  # With nowhere to send the player, the session ends.
  defp warp_to_fallback(state) do
    {map, x, y} = @fallback_cell

    case WarpHandler.warp(state, map, x, y) do
      {:ok, warped} -> {:noreply, warped}
      {:error, reason} -> {:stop, {:shutdown, reason}, state}
    end
  end

  @spec spawn_touch(map()) :: map()
  defp spawn_touch(%{game_state: game_state} = state) do
    case TouchHandler.warp_underfoot(game_state) do
      %Warp{} = warp ->
        PlayerSession.warp(self(), warp.to_map, warp.to_x, warp.to_y)
        state

      nil ->
        scan_landing(state)
    end
  end

  defp scan_landing(%{swing_landing: %{correction: cell} = landing} = state)
       when not is_nil(cell) do
    scanned = TouchHandler.scan(state)

    if scanned.interaction_lock != state.interaction_lock do
      NpcInteractionHandler.after_script(scanned, &correct_warp_cell(&1, landing), :touch)
    else
      correct_warp_cell(scanned, landing)
    end
  end

  defp scan_landing(state), do: TouchHandler.scan(state)

  # The spawn/visibility flows only carry a unit's sprite state and status
  # icons to *other* observers, and the on-apply broadcasts during `init` fire
  # before the player is in the spatial index — so nothing tells the owner
  # about state restored at login (the cart re-mounted by `load_on_spawn`,
  # persisted statuses). As at login in the reference, send the player their own
  # options and EFST icons.
  defp send_own_status_sync(connection_pid, char_id) do
    MessageRouter.send_to(connection_pid, StatusDisplay.state_packet(:player, char_id))

    :player
    |> StatusDisplay.active_icons(char_id)
    |> Enum.each(&MessageRouter.send_to(connection_pid, &1))
  end

  # Sends the cart dump on map load only for a mounted player; an unmounted
  # player has an empty cart and needs no CartInfo.
  defp maybe_send_cart_info(_connection_pid, %{cart_type: 0}), do: :ok

  defp maybe_send_cart_info(connection_pid, %{cart: cart}) do
    MessageRouter.send_to(connection_pid, InventoryView.cart_info(cart))
  end

  defp send_skill_unit_snapshot(game_state) do
    SkillUnitManager.snapshot_for(
      game_state.character_id,
      game_state.map_name,
      game_state.x,
      game_state.y,
      game_state.view_range
    )
  end

  # Landing in a castle the player's guild owns grants the castle regeneration
  # bonus. A warp sets it already; the warp acknowledgement grants it too for
  # relocations that only carry the game state (item scripts).
  defp landing_castle(%{map_name: map, guild_id: guild_id}),
    do: if(CastleStore.owned_by_guild?(map, guild_id), do: map)
end
