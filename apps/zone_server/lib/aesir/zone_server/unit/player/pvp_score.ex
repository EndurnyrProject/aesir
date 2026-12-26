defmodule Aesir.ZoneServer.Unit.Player.PvpScore do
  @moduledoc """
  A player's score on a PvP map: points, kills and deaths.

  Every entry on a scored PvP map starts the score over at 5 points, and so
  does PvP being switched on around the player. A death costs 5 points and a
  kill gives 1; a player whose points fall below 0 is respawned by the server
  (`HealthHandler`). A map with the `pvp_nocalcrank` flag keeps no score.
  """

  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.StateCommit

  @start %{pvp_point: 5, pvp_won: 0, pvp_lost: 0}

  @doc "Whether deaths and kills on `map_name` are scored."
  @spec scored?(String.t()) :: boolean()
  def scored?(map_name),
    do: MapFlags.get(map_name, :pvp) and not MapFlags.get(map_name, :pvp_nocalcrank)

  @doc "Starts the score over for a player on a PvP map; no other map touches it."
  @spec start(SessionState.t()) :: SessionState.t()
  def start(%{game_state: %{map_name: map_name}} = state),
    do: if(MapFlags.get(map_name, :pvp), do: put(state, @start), else: state)

  @doc "Sets the player's points to 0."
  @spec clear_points(SessionState.t()) :: SessionState.t()
  def clear_points(%{game_state: %{pvp_point: 0}} = state), do: state
  def clear_points(state), do: put(state, %{pvp_point: 0})

  defp put(%{game_state: game_state} = state, score) do
    CharacterPersistence.update_character(game_state.character_id, score, async: true)
    StateCommit.commit(state, struct!(game_state, score))
  end
end
