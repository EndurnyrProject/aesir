defmodule Aesir.ZoneServer.Unit.Broadcast do
  @moduledoc """
  Helper functions for broadcasting packets to players in the zone server.

  Centralizes the "resolve player session and push a packet" pattern that was
  previously duplicated across combat, mob and movement code.

  Spatial membership defines observer eligibility here. Connected corpses
  remain observers; callers that require living participants must classify
  authoritative unit state before invoking a broadcast.
  """
  require Logger

  alias Aesir.Commons.Metrics
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry
  alias Phoenix.PubSub

  @doc """
  Sends a packet to a single player by character id. A player of this node is
  found in its registry; only one who is not here is looked up in the cluster.

  Silently ignores players that are no longer registered (e.g. disconnected).
  """
  @spec to_player(integer(), struct()) :: :ok
  def to_player(char_id, packet) do
    dispatch(char_id, packet)
    :ok
  end

  defp dispatch(char_id, packet) do
    with {:error, :not_found} <- UnitRegistry.get_player_pid(char_id),
         {:error, :not_online} <- Directory.whereis(char_id) do
      Logger.debug("Player #{char_id} not found during broadcast, likely disconnected")
      :not_found
    else
      {:ok, %{pid: pid}} -> PlayerSession.send_packet(pid, packet)
      {:ok, pid} -> PlayerSession.send_packet(pid, packet)
    end
  end

  @doc """
  Sends a packet to a list of players.

  ## Options
    - `exclude_id`: A character id to skip (e.g. the sender).
  """
  @spec to_players(Enumerable.t(), struct(), exclude_id: integer()) :: :ok
  def to_players(char_ids, packet, opts \\ []) do
    ensure_area_delivery!(packet)
    send_to_players(char_ids, packet, opts)
  end

  @doc """
  Sends a packet to every player within `range` cells of a map position. For a
  map another node runs, that node picks the players and sends; nothing is sent
  for a map no node runs.

  Accepts the same `:exclude_id` option as `to_players/3`.
  """
  @spec to_in_range(String.t(), integer(), integer(), integer(), struct(), exclude_id: integer()) ::
          :ok
  def to_in_range(map_name, x, y, range, packet, opts \\ []) do
    ensure_area_delivery!(packet)

    if Owner.serves?(map_name) do
      map_name
      |> SpatialIndex.get_players_in_range(x, y, range)
      |> send_to_players(packet, opts)
    else
      to_owner(map_name, [map_name, x, y, range, packet, opts])
    end
  end

  defp to_owner(map_name, args) do
    case Owner.lookup(map_name) do
      {:remote, peer} ->
        :erpc.cast(peer, Owner, :run_local, [map_name, __MODULE__, :to_in_range, args])

      _down ->
        :ok
    end
  end

  @doc """
  Sends a packet to every player who sees `game_state`'s player now, that player
  included. They are looked up by position: `visible_players` is only refreshed
  when the player itself moves, so it misses those who came up to it since and
  keeps those who left.

  Accepts the same `:exclude_id` option as `to_players/3`.
  """
  @spec to_visible_players(PlayerState.t(), struct(), exclude_id: integer()) :: :ok
  def to_visible_players(game_state, packet, opts \\ []) do
    to_in_range(
      game_state.map_name,
      game_state.x,
      game_state.y,
      game_state.view_range,
      packet,
      opts
    )
  end

  defp send_to_players(char_ids, packet, opts) do
    started = if Metrics.enabled?(), do: System.monotonic_time()
    exclude_id = Keyword.get(opts, :exclude_id)

    recipients =
      char_ids
      |> Enum.reject(&(&1 == exclude_id))
      |> Enum.count(&(dispatch(&1, packet) == :ok))

    if started do
      Metrics.elapsed(:"aesir.broadcast.duration", started)
      Metrics.record(:"aesir.broadcast.recipients", recipients)
    end

    :ok
  end

  defp ensure_area_delivery!(packet) do
    if MessageRouter.delivery_scope(packet) == :owner_only do
      raise ArgumentError, "owner-only messages cannot use generic broadcasts"
    end
  end

  @doc """
  Subscribes the calling process to mob despawn events for a map.

  Player sessions subscribe at spawn so they can drop a combat target when the
  mob they were attacking dies, without the mob having to know about them.
  """
  @spec subscribe_mob_despawns(String.t()) :: :ok
  def subscribe_mob_despawns(map_name) do
    PubSub.subscribe(Aesir.PubSub, mob_despawn_topic(map_name))
  end

  @doc """
  Unsubscribes the calling process from a map's mob despawn events.

  Used when a player warps away so the session stops reacting to mob despawns on
  the map it just left.
  """
  @spec unsubscribe_mob_despawns(String.t()) :: :ok
  def unsubscribe_mob_despawns(map_name) do
    PubSub.unsubscribe(Aesir.PubSub, mob_despawn_topic(map_name))
  end

  @doc """
  Publishes a mob despawn so players on that map can react (e.g. clear combat).
  """
  @spec publish_mob_despawn(String.t(), integer()) :: :ok | {:error, term()}
  def publish_mob_despawn(map_name, mob_id) do
    PubSub.broadcast(Aesir.PubSub, mob_despawn_topic(map_name), {:mob_despawned, mob_id})
  end

  # Normalized so the topic matches whether or not the caller's map name still
  # carries the ".gat" suffix (mobs keep it, players don't).
  @spec mob_despawn_topic(String.t()) :: String.t()
  defp mob_despawn_topic(map_name) do
    "zone:#{String.replace_suffix(map_name, ".gat", "")}:mob_despawns"
  end
end
