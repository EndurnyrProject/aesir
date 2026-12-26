defmodule Aesir.ZoneServer.Unit.Player.Handlers.VisibilityHandler do
  @moduledoc """
  Player-facing visibility glue: another player entering or leaving this
  session's view.

  On entry the entering unit's `UnitSpawn` (built by `SpawnView`), its active
  status icons, its hat effects, its board when it is running an open vending shop, and its chat
  room bubble when it owns one are pushed to this session's connection. On exit a `UnitDespawn` vanish packet
  is sent.

  Also owns the Coordinator-broadcast vanish packets that double as visibility
  bookkeeping (`ItemVanished`, `SkillUnitDespawn`): the packet is forwarded and
  the id dropped from the matching visible set so re-entering range re-spawns it.
  """

  import Bitwise, only: [band: 2, bor: 2]

  alias Aesir.Net.ItemVanished
  alias Aesir.Net.SkillUnitDespawn
  alias Aesir.Net.UnitDespawn
  alias Aesir.Net.VendingBoardShown
  alias Aesir.ZoneServer.Constants.DespawnReason
  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Mmo.Option
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage, as: SkillUnitStorage
  alias Aesir.ZoneServer.Mmo.StatusEffect.StatusDisplay
  alias Aesir.ZoneServer.Mmo.WaitingRoom
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Concealment
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Homunculus.SpawnView, as: HomunculusSpawnView
  alias Aesir.ZoneServer.Unit.Pet.PetState
  alias Aesir.ZoneServer.Unit.Pet.SpawnView, as: PetSpawnView
  alias Aesir.ZoneServer.Unit.Player.Handlers.WaitingRoomHandler
  alias Aesir.ZoneServer.Unit.Player.HatEffects
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.SpawnView
  alias Aesir.ZoneServer.Unit.Player.StateCommit
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry
  alias Aesir.ZoneServer.Unit.Vending.Registry, as: VendingRegistry

  @doc "Refreshes currently visible concealed units only for this session's observer."
  @spec refresh_concealment(SessionState.t()) :: SessionState.t()
  def refresh_concealment(%{game_state: player} = state) do
    reveal? = PlayerState.intravision?(player)

    players = SpatialIndex.get_visible_players(player.character_id)

    for {type, ids} <- [player: players, mob: player.visible_mobs],
        id <- ids || [],
        {type, id} != {:player, player.character_id} do
      refresh_concealed_unit(type, id, player.map_name, reveal?, state.connection_pid)
    end

    state
  end

  defp refresh_concealed_unit(type, id, map_name, reveal?, connection_pid) do
    with {:ok, {_module, %{map_name: ^map_name} = unit, _pid}} <- UnitRegistry.get_unit(type, id),
         packet = StatusDisplay.state_packet(type, id),
         options = bor(Map.get(unit, :option, 0) || 0, packet.effect_state),
         0 <- band(options, Option.id(:invisible)),
         true <- Concealment.concealed?(packet.effect_state) do
      MessageRouter.send_to(connection_pid, Concealment.reveal(packet, reveal?))
    else
      _not_visible_or_concealed -> :ok
    end
  end

  @doc """
  Sends the entering player's spawn packet, active icons and (if any) vending
  board to this session. Reads the other player's state straight from the
  registry instead of round-tripping through their process to fetch it.
  """
  @spec entered_view(non_neg_integer(), map()) :: {:noreply, map()}
  def entered_view(other_char_id, state) do
    case UnitRegistry.get_unit(:player, other_char_id) do
      {:ok, {_module, %PlayerState{} = other_game_state, _pid}} ->
        spawn_packet =
          Concealment.reveal(
            SpawnView.build(other_game_state),
            PlayerState.intravision?(state.game_state)
          )

        MessageRouter.send_to(state.connection_pid, spawn_packet)
        send_active_icons(:player, other_char_id, state.game_state.character_id)
        HatEffects.send_active(state.connection_pid, other_game_state)
        maybe_send_vending_board(state.connection_pid, other_char_id)
        maybe_send_room_info(state.connection_pid, other_game_state)

      _ ->
        :ok
    end

    {:noreply, state}
  end

  @doc """
  Sends a vanish packet to this session for a player that left its view.
  """
  @spec left_view(non_neg_integer(), map()) :: {:noreply, map()}
  def left_view(other_char_id, state) do
    packet = %UnitDespawn{
      gid: other_char_id,
      reason: DespawnReason.out_of_sight()
    }

    MessageRouter.send_to(state.connection_pid, packet)

    {:noreply, state}
  end

  @doc "Reconciles a Homunculus entry event against current world visibility."
  @spec homunculus_entered_view(pos_integer(), map()) :: {:noreply, map()}
  def homunculus_entered_view(gid, state), do: reconcile_homunculus_visibility(gid, state)

  @doc "Reconciles a Homunculus leave event against current world visibility."
  @spec homunculus_left_view(pos_integer(), map()) :: {:noreply, map()}
  def homunculus_left_view(gid, state), do: reconcile_homunculus_visibility(gid, state)

  @doc "Sends one death packet and clears a visible Homunculus from this observer."
  @spec homunculus_died(pos_integer(), map()) :: {:noreply, map()}
  def homunculus_died(gid, state), do: homunculus_vanished(gid, DespawnReason.died(), state)

  @doc """
  Sends one despawn with `reason` and clears a visible Homunculus from this
  observer; a Homunculus it does not see is ignored.
  """
  @spec homunculus_vanished(pos_integer(), non_neg_integer(), map()) :: {:noreply, map()}
  def homunculus_vanished(gid, reason, state) do
    if MapSet.member?(state.game_state.visible_homunculi, gid) do
      MessageRouter.send_to(state.connection_pid, %UnitDespawn{gid: gid, reason: reason})

      publish_homunculus_visibility(state, gid, false)
    else
      {:noreply, state}
    end
  end

  @doc "Reconciles a pet entry event against current world visibility."
  @spec pet_entered_view(pos_integer(), map()) :: {:noreply, map()}
  def pet_entered_view(gid, state), do: reconcile_pet_visibility(gid, state)

  @doc "Reconciles a pet leave event against current world visibility."
  @spec pet_left_view(pos_integer(), map()) :: {:noreply, map()}
  def pet_left_view(gid, state), do: reconcile_pet_visibility(gid, state)

  @doc """
  Sends one despawn with `reason` and clears a visible pet from this observer;
  a pet it does not see is ignored.
  """
  @spec pet_vanished(pos_integer(), non_neg_integer(), map()) :: {:noreply, map()}
  def pet_vanished(gid, reason, state) do
    if MapSet.member?(state.game_state.visible_pets, gid) do
      MessageRouter.send_to(state.connection_pid, %UnitDespawn{gid: gid, reason: reason})
      publish_pet_visibility(state, gid, false)
    else
      {:noreply, state}
    end
  end

  @doc "Forwards a ground-item vanish and forgets the item."
  @spec item_vanished(ItemVanished.t(), map()) :: {:noreply, map()}
  def item_vanished(%ItemVanished{ground_id: ground_id} = packet, state) do
    forward(state, packet)
    game_state = state.game_state
    visible_items = MapSet.delete(game_state.visible_items, ground_id)
    {:noreply, StateCommit.commit(state, %{game_state | visible_items: visible_items})}
  end

  @doc """
  Forwards a skill-unit despawn and forgets the group unless it is still alive
  and merely left view, in which case walking back re-spawns it from the diff.
  """
  @spec skill_unit_despawned(SkillUnitDespawn.t(), map()) :: {:noreply, map()}
  def skill_unit_despawned(%SkillUnitDespawn{group_id: group_id, reason: reason} = packet, state) do
    forward(state, packet)
    game_state = state.game_state

    if reason != :SKILL_UNIT_DESPAWN_REASON_LEFT_VIEW and SkillUnitStorage.get(group_id) do
      {:noreply, state}
    else
      visible = MapSet.delete(game_state.visible_skill_units, group_id)
      {:noreply, StateCommit.commit(state, %{game_state | visible_skill_units: visible})}
    end
  end

  defp forward(%{connection_pid: nil}, _packet), do: :ok
  defp forward(%{connection_pid: pid}, packet), do: MessageRouter.send_to(pid, packet)

  defp reconcile_homunculus_visibility(gid, state) do
    visible? = MapSet.member?(state.game_state.visible_homunculi, gid)

    case {current_homunculus(gid, state.game_state), visible?} do
      {{:visible, homunculus}, false} ->
        MessageRouter.send_to(state.connection_pid, HomunculusSpawnView.build(homunculus))
        send_active_icons(:homunculus, gid, state.game_state.character_id)
        publish_homunculus_visibility(state, gid, true)

      {:hidden, true} ->
        MessageRouter.send_to(state.connection_pid, %UnitDespawn{
          gid: gid,
          reason: DespawnReason.out_of_sight()
        })

        publish_homunculus_visibility(state, gid, false)

      _unchanged ->
        {:noreply, state}
    end
  end

  defp current_homunculus(gid, player) do
    with {:ok, {_module, %HomunculusState{} = homunculus, _pid}} <-
           UnitRegistry.get_unit(:homunculus, gid),
         {:ok, {x, y, map_name}} <- SpatialIndex.get_unit_position(:homunculus, gid),
         true <- map_name == player.map_name,
         true <- Geometry.in_tile_range?(player.x, player.y, x, y, player.view_range) do
      {:visible, homunculus}
    else
      _ -> :hidden
    end
  end

  defp publish_homunculus_visibility(state, gid, visible?) do
    game_state = update_visible_homunculus(state.game_state, gid, visible?)
    {:noreply, StateCommit.commit(state, game_state)}
  end

  defp update_visible_homunculus(game_state, gid, true) do
    %{game_state | visible_homunculi: MapSet.put(game_state.visible_homunculi, gid)}
  end

  defp update_visible_homunculus(game_state, gid, false) do
    %{game_state | visible_homunculi: MapSet.delete(game_state.visible_homunculi, gid)}
  end

  defp reconcile_pet_visibility(gid, state) do
    visible? = MapSet.member?(state.game_state.visible_pets, gid)

    case {current_pet(gid, state.game_state), visible?} do
      {{:visible, pet}, false} ->
        MessageRouter.send_to(state.connection_pid, PetSpawnView.build(pet))
        publish_pet_visibility(state, gid, true)

      {:hidden, true} ->
        MessageRouter.send_to(state.connection_pid, %UnitDespawn{
          gid: gid,
          reason: DespawnReason.out_of_sight()
        })

        publish_pet_visibility(state, gid, false)

      _unchanged ->
        {:noreply, state}
    end
  end

  defp current_pet(gid, player) do
    with {:ok, {_module, %PetState{} = pet, _pid}} <- UnitRegistry.get_unit(:pet, gid),
         {:ok, {x, y, map_name}} <- SpatialIndex.get_unit_position(:pet, gid),
         true <- map_name == player.map_name,
         true <- Geometry.in_tile_range?(player.x, player.y, x, y, player.view_range) do
      {:visible, pet}
    else
      _ -> :hidden
    end
  end

  defp publish_pet_visibility(%{game_state: game_state} = state, gid, visible?) do
    visible_pets =
      if visible?,
        do: MapSet.put(game_state.visible_pets, gid),
        else: MapSet.delete(game_state.visible_pets, gid)

    {:noreply, StateCommit.commit(state, %{game_state | visible_pets: visible_pets})}
  end

  defp maybe_send_vending_board(connection_pid, char_id) do
    case VendingRegistry.get(char_id) do
      {:ok, %{title: title, shop_id: shop_id}} ->
        MessageRouter.send_to(connection_pid, %VendingBoardShown{
          unit_id: char_id,
          title: title,
          shop_id: shop_id
        })

      :error ->
        :ok
    end
  end

  defp maybe_send_room_info(_connection_pid, %PlayerState{waiting_room: nil}), do: :ok

  defp maybe_send_room_info(connection_pid, %PlayerState{waiting_room: room_id} = other) do
    with {:ok, room} <- WaitingRoom.get(room_id),
         true <- WaitingRoom.owner?(room, other.character_id) do
      MessageRouter.send_to(connection_pid, WaitingRoomHandler.info_packet(room))
    end

    :ok
  end

  defp send_active_icons(unit_type, subject_id, observer_id) do
    unit_type
    |> StatusDisplay.active_icons(subject_id)
    |> Enum.each(&Broadcast.to_player(observer_id, &1))
  end
end
