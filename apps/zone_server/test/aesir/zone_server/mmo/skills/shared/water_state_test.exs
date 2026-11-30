defmodule Aesir.ZoneServer.Mmo.Skills.Shared.WaterStateTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup

  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Cell, as: MapCell
  alias Aesir.ZoneServer.Map.GatType
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Skills.Shared.WaterState
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  setup :setup_ets_tables

  @player %PlayerState{character_id: 4_101, map_name: "prontera", x: 20, y: 20}

  defp put_map(water?) do
    map = MapData.new("prontera", 40, 40)
    map = if water?, do: MapData.set_cell(map, 20, 20, GatType.water()), else: map
    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", map})
  end

  test "Hidden Water passes without map water" do
    put_map(false)
    :ok = StatusStorage.apply_status(:player, 4_101, :sc_suiton, val1: 1)

    assert WaterState.water?(@player)
  end

  test "a Deluge cell without the status is refused" do
    put_map(false)
    :ok = MapCell.put("prontera", 20, 20, :deluge, 43, consumable_water: 43)

    refute WaterState.water?(@player)
  end

  test "map water under a Deluge cell passes" do
    put_map(true)
    :ok = MapCell.put("prontera", 20, 20, :deluge, 43, consumable_water: 43)

    assert WaterState.water?(@player)
  end

  test "map water under a Water Ball token passes" do
    put_map(true)
    :ok = MapCell.put("prontera", 20, 20, :skill_unit, 42, consumable_water: {:water_ball, 42})

    assert WaterState.water?(@player)
  end
end
