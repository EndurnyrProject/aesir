defmodule Aesir.ZoneServer.Unit.Player.Handoff do
  @moduledoc """
  The move of a player to a map another zone node runs, on the node it leaves.

  `prepare/3` runs before the player leaves its map: it finds the destination
  zone and issues the token the client enters it with. A refusal leaves the
  player where it stands. `begin/1` runs after the departure: it redirects the
  client and lets its connection go. A prepared move has no `began_at`; one
  whose client was redirected has (`redirected?/1`).

  From then on the session has no client. It stays the only writer of the
  character and handles every message as usual, except that

    * what it sends the client waits in `outbox`, oldest first, for the
      session on the other node (`send_frame/2`);
    * warps wait in `deferred`, oldest first, and happen after the arrival
      (`defer_warp/2`);
    * input the old connection had already forwarded is dropped.

  The client has 30 s to arrive, as in the reference. After that, or when the
  account or the character logs in again, the session logs out as a
  disconnected one does, from the map the move put it on, and `abandon/1` makes
  the token useless.
  """

  use TypedStruct

  require Logger

  alias Aesir.Commons.Cluster
  alias Aesir.Commons.InterServer.PubSub
  alias Aesir.Commons.Network.QuinnetCodec
  alias Aesir.Commons.SessionManager
  alias Aesir.Net.ZoneServerInfo
  alias Aesir.ZoneServer.Config.ServerInfo
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.SessionTimers

  @arrival_ms 30_000

  @typedoc "Where the client goes and the single-use token it enters with."
  @type ticket :: %{
          node: node(),
          ip: String.t(),
          port: non_neg_integer(),
          token: binary(),
          map: String.t()
        }

  @typedoc "A message for the client: its channel, and its envelope tag with the message."
  @type frame :: {QuinnetCodec.channel(), {atom(), struct()}}

  typedstruct do
    # `nil` once the move was abandoned.
    field :ticket, ticket()
    # The destination's flags as its node had them at `prepare/3`.
    field :flags, %{MapFlags.flag() => boolean()}, default: %{}
    # Monotonic ms of this node, for how long the move took.
    field :began_at, integer()
    field :deadline, reference()
    field :outbox, [frame()], default: []
    field :deferred, [term()], default: []
  end

  @doc "Whether the client of a session was sent to another node, so the session has none."
  defguard redirected?(state) when state.handoff.began_at != nil

  @doc """
  Gets the ticket for a move to `map`, which `node` runs. Without an online zone
  there, or without the account's session, nothing changes and the player stays.
  """
  @spec prepare(SessionState.t(), node(), String.t()) ::
          {:ok, SessionState.t()} | {:error, :map_unavailable}
  def prepare(%SessionState{game_state: player} = state, node, map) do
    with {:ok, zone} <- Cluster.online_zone(ServerInfo.cluster_id(), node),
         {:ok, token} <-
           SessionManager.issue_zone_token(player.account_id, player.character_id, %{
             from: self(),
             map: map
           }) do
      ip = zone.ip |> :inet.ntoa() |> to_string()
      ticket = %{node: node, ip: ip, port: zone.port, token: token, map: map}
      {:ok, %{state | handoff: %__MODULE__{ticket: ticket, flags: MapFlags.flags(map)}}}
    else
      {:error, reason} ->
        Logger.warning(
          "Player #{player.character_id} cannot move to #{map} on #{node}: #{reason}"
        )

        {:error, :map_unavailable}
    end
  end

  @doc """
  Sends the client of a prepared move to its destination and lets its connection
  go. This session then holds the account's presence, hears its kicks and gives
  the client 30 s to arrive.
  """
  @spec begin(SessionState.t()) :: SessionState.t()
  def begin(%SessionState{handoff: %__MODULE__{ticket: ticket, began_at: nil} = handoff} = state) do
    %{game_state: player, connection_pid: connection} = state
    began_at = System.monotonic_time(:millisecond)
    hold_presence(player)
    :ok = PubSub.subscribe_to_kicks(player.account_id)
    deadline = SessionTimers.send_after({:handoff, {:deadline, ticket.token}}, @arrival_ms)

    MessageRouter.send_to(connection, %ZoneServerInfo{
      char_id: player.character_id,
      map_name: ticket.map,
      ip: ticket.ip,
      port: ticket.port,
      auth_token: ticket.token
    })

    send(connection, :session_moved)
    Process.demonitor(state.connection_monitor_ref, [:flush])

    %{
      state
      | connection_pid: self(),
        connection_monitor_ref: nil,
        handoff: %{handoff | began_at: began_at, deadline: deadline}
    }
  end

  # The presence follows the connection of a player that arrived from another node.
  defp hold_presence(%PlayerState{character_id: id, account_id: account}) do
    with {:ok, %{character_id: ^id} = user} <- SessionManager.get_online_user(account),
         :ok <- SessionManager.rebind_online(account, user, self()) do
      :ok
    else
      _not_held -> Logger.warning("Player #{id} changes node without its online presence")
    end
  end

  @doc """
  How the saves of a session read the flags of the map its player stands on. A
  destination can stop running while the player is on the way: its flags are then
  those it had at `prepare/3`, so the player is still saved.
  """
  @spec flag_reader(SessionState.t()) :: MapFlags.reader()
  def flag_reader(%{handoff: %__MODULE__{flags: known}}),
    do: fn map, flag -> map |> current_flags(known) |> Map.get(flag, false) end

  def flag_reader(_state), do: &MapFlags.get/2

  defp current_flags(map, known) do
    case Owner.call(map, MapFlags, :flags, [map], kind: :read, timeout: 1_000) do
      {:ok, flags} -> flags
      {:error, :map_unavailable} -> known
    end
  rescue
    # The node running the map is stopping: its tables are already gone.
    ArgumentError -> known
  end

  @doc "Sends `frame` to the session's client, or keeps it for the arrival when it has none."
  @spec send_frame(SessionState.t(), {:send, QuinnetCodec.channel(), {atom(), struct()}}) ::
          SessionState.t()
  def send_frame(state, {:send, channel, payload}) when redirected?(state),
    do: update_in(state.handoff.outbox, &(&1 ++ [{channel, payload}]))

  def send_frame(state, frame) do
    send(state.connection_pid, frame)
    state
  end

  @doc "Keeps a warp `request`, a message the session handles, for after the arrival."
  @spec defer_warp(SessionState.t(), term()) :: SessionState.t()
  def defer_warp(state, request) when redirected?(state),
    do: update_in(state.handoff.deferred, &(&1 ++ [request]))

  @doc """
  Gives up a move that is not completed, so its client can no longer arrive. A
  token issued since then is left alone. Without a move it does nothing.
  """
  @spec abandon(SessionState.t()) :: SessionState.t()
  def abandon(%{handoff: %__MODULE__{ticket: %{token: token}} = handoff} = state) do
    %{account_id: account, character_id: id} = state.game_state
    _used_or_replaced = SessionManager.consume_zone_token(account, id, token)
    %{state | handoff: %{handoff | ticket: nil}}
  end

  def abandon(state), do: state
end
