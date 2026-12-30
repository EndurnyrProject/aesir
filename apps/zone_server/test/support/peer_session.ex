defmodule Aesir.ZoneServer.PeerSession do
  @moduledoc """
  Stands in for the session of a player that lives on a peer node.

  It owns the player's registrations there and reports each request it receives
  to the test as `{:peer_session, char_id, request}`. A script operation answers
  the player unchanged.
  """
  use GenServer

  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @doc "Starts the session of `player` on `peer`, reporting to the calling test."
  @spec start(node(), PlayerState.t()) :: pid()
  def start(peer, player) do
    {:ok, pid} = :erpc.call(peer, GenServer, :start, [__MODULE__, {player, self()}])
    pid
  end

  @impl GenServer
  def init({player, test}) do
    :ok = UnitRegistry.register_player(player, self())
    {:ok, _entry} = Directory.register(player)
    {:ok, {player, test}}
  end

  @impl GenServer
  def handle_call({:npc, {:attach_script, _script, _gid, _force?}} = request, _from, state) do
    {player, test} = report(request, state)
    {:reply, {:ok, %{game_state: player, connection_pid: test}}, state}
  end

  def handle_call(request, _from, state) do
    {player, _test} = report(request, state)
    {:reply, {:ok, player}, state}
  end

  @impl GenServer
  def handle_cast(request, state), do: {:noreply, report(request, state)}

  defp report(request, {player, test} = state) do
    send(test, {:peer_session, player.character_id, request})
    state
  end
end
