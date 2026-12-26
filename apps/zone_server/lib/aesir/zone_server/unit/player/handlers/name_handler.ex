defmodule Aesir.ZoneServer.Unit.Player.Handlers.NameHandler do
  @moduledoc """
  Resolves entity-name requests for the units in the player's view.

  Answers player, mob and NPC name requests with one `NameResponse`: players
  fill party/guild/position, mobs/NPCs leave them empty.
  """

  require Logger

  alias Aesir.Net.NameResponse
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Guild.Manager, as: GuildManager
  alias Aesir.ZoneServer.Guild.State, as: GuildState
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @doc """
  Processes a name request (`NameRequest`).

  Resolves the id against, in order: the player's own character, the players
  and the mobs in view, and finally static NPC placements. A unit that came up
  to the player since it last moved is in view by its position, before the
  visible sets hold it. An id
  that resolves nowhere is ignored (out of view range). An NPC answers only
  when it is on the player's map and within `Config.view_range/0` cells on
  both axes.
  """
  @spec handle_name_request(integer(), map()) :: {:noreply, map()}
  def handle_name_request(
        entity_id,
        %{game_state: game_state, connection_pid: connection_pid} = state
      ) do
    cond do
      entity_id == game_state.character_id ->
        MessageRouter.send_to(connection_pid, %NameResponse{
          gid: game_state.character_id,
          name: game_state.character_name,
          party_name: party_name(game_state.party_id),
          guild_name: guild_name(game_state.guild_id),
          position_name: position_name(game_state.guild_id, game_state.character_id)
        })

      in_view?(game_state, :player, game_state.visible_players, entity_id) ->
        case UnitRegistry.get_unit(:player, entity_id) do
          {:ok, {_module, player_state, _pid}} ->
            MessageRouter.send_to(connection_pid, %NameResponse{
              gid: entity_id,
              name: player_state.character_name,
              party_name: party_name(player_state.party_id),
              guild_name: guild_name(player_state.guild_id),
              position_name: position_name(player_state.guild_id, entity_id)
            })

          {:error, :not_found} ->
            Logger.warning(
              "Player #{entity_id} in visible set but not found in registry (lagged client)"
            )
        end

      in_view?(game_state, :mob, game_state.visible_mobs, entity_id) ->
        case UnitRegistry.get_unit(:mob, entity_id) do
          {:ok, {_module, mob_state, _pid}} ->
            MessageRouter.send_to(connection_pid, %NameResponse{
              gid: entity_id,
              name: MobState.display_name(mob_state)
            })

          {:error, :not_found} ->
            Logger.warning(
              "Mob #{entity_id} in visible set but not found in registry (lagged client)"
            )
        end

      true ->
        reply_npc_name(connection_pid, game_state, entity_id)
    end

    {:noreply, state}
  end

  defp in_view?(game_state, type, visible, unit_id),
    do: MapSet.member?(visible, unit_id) or in_range?(game_state, type, unit_id)

  defp in_range?(%{map_name: map, x: x, y: y}, type, unit_id) do
    case SpatialIndex.get_unit_position(type, unit_id) do
      {:ok, {unit_x, unit_y, ^map}} ->
        Geometry.in_tile_range?(x, y, unit_x, unit_y, Config.view_range())

      _elsewhere ->
        false
    end
  end

  defp in_range?(_game_state, _type, _unit_id), do: false

  # Resolves a party_id to its party name, defaulting to the proto3 zero-value
  # for a player with no party or a stale party_id (entry not live).
  defp party_name(0), do: ""

  defp party_name(party_id) do
    case PartyManager.get(party_id) do
      {:ok, party_state} -> party_state.name
      {:error, :not_found} -> ""
    end
  end

  # Resolves a guild_id to its guild name, defaulting to the proto3 zero-value
  # for a guild-less player or a stale guild_id (entry not live).
  defp guild_name(0), do: ""

  defp guild_name(guild_id) do
    case GuildManager.get(guild_id) do
      {:ok, guild_state} -> guild_state.name
      {:error, :not_found} -> ""
    end
  end

  # Resolves a member's current position title within their guild, defaulting to
  # the proto3 zero-value for a guild-less player, a stale guild_id, or a member
  # whose position slot is unnamed/absent.
  defp position_name(0, _char_id), do: ""

  defp position_name(guild_id, char_id) do
    case GuildManager.get(guild_id) do
      {:ok, state} ->
        case GuildState.position_of(state, char_id) do
          nil -> ""
          position -> position.name
        end

      {:error, :not_found} ->
        ""
    end
  end

  # Resolves entity_id to a static NPC placement and replies with its name.
  # Reached only after the own-char, player and mob branches
  # decline the id; an id that resolves to no NPC module, or to an NPC on
  # another map (a floating NPC is on none) or past the view range, is ignored.
  defp reply_npc_name(connection_pid, game_state, entity_id) do
    with {:ok, {_module, %{map: map} = placement}} when is_binary(map) <-
           NpcRegistry.module_for_unit(entity_id),
         %{map_name: ^map, x: x, y: y} <- game_state,
         true <- Geometry.in_tile_range?(x, y, placement.x, placement.y, Config.view_range()) do
      MessageRouter.send_to(connection_pid, %NameResponse{gid: entity_id, name: placement.name})
    else
      _not_in_view ->
        Logger.debug("Ignoring name request for entity #{entity_id} (not in view range)")
    end
  end
end
