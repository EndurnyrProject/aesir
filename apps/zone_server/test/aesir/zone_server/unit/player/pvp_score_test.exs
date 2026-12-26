defmodule Aesir.ZoneServer.Unit.Player.PvpScoreTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Gm.Commands.PvpOn
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.PvpScore
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @map "pvp_score_test"

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    stub(CharacterPersistence, :update_character, fn _, _, _ -> {:ok, nil} end)
    :ok
  end

  test "a player entering a PvP map starts over at 5 points, no kills and no deaths" do
    :ok = MapFlags.set_runtime(@map, :pvp, true)

    assert %{pvp_point: 5, pvp_won: 0, pvp_lost: 0} = PvpScore.start(session()).game_state
  end

  test "any other map leaves the score" do
    assert %{pvp_point: -3, pvp_won: 2, pvp_lost: 1} = PvpScore.start(session()).game_state
  end

  test "switching PvP on starts the players on the map over, once" do
    %{game_state: player} = session()
    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    elsewhere = build(:player_state, map_name: "geffen")

    :ok =
      UnitRegistry.register_unit(:player, elsewhere.character_id, PlayerState, elsewhere, self())

    {:ok, _message} = PvpOn.execute([], %{game_state: player})
    assert_received {:combat, :start_pvp_score}
    refute_received {:combat, :start_pvp_score}

    {:ok, _message} = PvpOn.execute([], %{game_state: player})
    refute_received {:combat, :start_pvp_score}
  end

  defp session do
    player = build(:player_state, map_name: @map, pvp_point: -3, pvp_won: 2, pvp_lost: 1)
    build(:session_state, game_state: player)
  end
end
