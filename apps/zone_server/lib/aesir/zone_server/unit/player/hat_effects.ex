defmodule Aesir.ZoneServer.Unit.Player.HatEffects do
  @moduledoc """
  The persistent visual effects (hat effects, footprints) item scripts turn on
  and off on a player.

  A change is shown to the player and to everyone who sees it. The full set is
  sent after the player's spawn to each new observer, and to the player itself on
  every map load. A `nocostume` map shows none of them; they stay on and show
  again on the next map.
  """

  alias Aesir.Net.UnitHatEffects
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.StateCommit

  @doc """
  Turns the effect `id` on or off. Setting it to what it already is does
  nothing. Before the first map load the change is only recorded: the load
  sends the full set.
  """
  @spec set(SessionState.t(), pos_integer(), boolean()) :: SessionState.t()
  def set(%{game_state: %{hat_effects: active} = game_state} = state, id, enabled?) do
    if id in active == enabled? do
      state
    else
      active = if enabled?, do: active ++ [id], else: List.delete(active, id)
      state = StateCommit.commit(state, %{game_state | hat_effects: active})
      if game_state.pending_map_load != :login, do: show_change(state, id, enabled?)
      state
    end
  end

  @doc "Sends every active effect of `game_state`'s player to one connection."
  @spec send_active(pid(), PlayerState.t()) :: :ok
  def send_active(_connection_pid, %PlayerState{hat_effects: []}), do: :ok

  def send_active(connection_pid, %PlayerState{hat_effects: active} = game_state) do
    unless hidden?(game_state),
      do: MessageRouter.send_to(connection_pid, packet(game_state, active, true))

    :ok
  end

  defp show_change(%{game_state: game_state} = state, id, enabled?) do
    unless hidden?(game_state) do
      packet = packet(game_state, [id], enabled?)
      MessageRouter.send_to(state.connection_pid, packet)
      Broadcast.to_visible_players(game_state, packet, exclude_id: game_state.character_id)
    end
  end

  defp hidden?(%PlayerState{map_name: map_name}), do: MapFlags.get(map_name, :nocostume)

  defp packet(game_state, ids, enabled?),
    do: %UnitHatEffects{gid: game_state.character_id, enabled: enabled?, effect_ids: ids}
end
