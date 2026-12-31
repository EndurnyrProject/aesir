defmodule Aesir.ZoneServer.Map.DestinationTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup

  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.Destination
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Woe.CastleDb
  alias Aesir.ZoneServer.Mmo.Woe.CastleStore

  setup :setup_ets_tables

  setup do
    for map <- ["geffen", "aldeg_cas01"], do: put_map(MapData.new(map, 300, 300))
    :ok
  end

  defp put_map(%MapData{name: name} = map),
    do: :ets.insert(EtsTable.table_for(:map_cache), {name, map})

  defp block(xs, ys, except) do
    for x <- xs, y <- ys, {x, y} != except do
      :ok = Cell.put("geffen", x, y, :test_blocker, x * 1_000 + y, blocks_movement: true)
    end
  end

  test "an open cell of an ordinary map restricts nothing" do
    assert Destination.describe("geffen", 100, 120, 0) ==
             {:ok,
              %Destination{
                map: "geffen",
                x: 100,
                y: 120,
                node: node(),
                vending: :ok,
                castle_regen?: false,
                endure_allowed?: true
              }}
  end

  test "a map this server does not know is reported" do
    assert Destination.describe("nowhere", 100, 120, 0) == {:error, :map_not_found}
  end

  test "a node that is stopping runs no map any more, once its tables are gone" do
    :ets.delete(EtsTable.table_for(:castle_states))
    assert Destination.describe("aldeg_cas01", 100, 120, 10) == {:error, :map_unavailable}

    :ets.delete(EtsTable.table_for(:map_cache))
    assert Destination.describe("geffen", 100, 120, 0) == {:error, :map_unavailable}
  end

  test "a blocked cell resolves to the nearest open one, up to five cells away" do
    block(95..105, 115..125, {105, 125})
    assert {:ok, %{x: 105, y: 125}} = Destination.describe("geffen", 100, 120, 0)

    block([105], [125], nil)
    assert {:ok, %{x: 100, y: 120}} = Destination.describe("geffen", 100, 120, 0)
  end

  test "vending is judged on the cell the player lands on, the map ban first" do
    novending = %{(120 * 300 + 101) => %{novending: true}}
    put_map(%{MapData.new("geffen", 300, 300) | dynamic_cells: novending})

    assert {:ok, %{vending: :ok}} = Destination.describe("geffen", 100, 120, 0)

    block(99..101, 119..121, {101, 120})

    assert {:ok, %{x: 101, y: 120, vending: {:error, :cell_restricted}}} =
             Destination.describe("geffen", 100, 120, 0)

    :ok = MapFlags.set_runtime("geffen", :novending, true)

    assert {:ok, %{vending: {:error, :map_restricted}}} =
             Destination.describe("geffen", 100, 120, 0)
  end

  test "a castle grants regeneration to its owners only and ends Endure for everyone" do
    :ok = CastleStore.init()
    {:ok, castle} = CastleDb.by_map("aldeg_cas01")

    :ok =
      CastleStore.hydrate(%{
        castle.id => %{
          guild_id: 10,
          economy: 0,
          defense: 0,
          invested_economy: 0,
          invested_defense: 0
        }
      })

    for {guild_id, owner?} <- [{10, true}, {20, false}, {0, false}, {nil, false}] do
      assert {:ok, %{castle_regen?: ^owner?, endure_allowed?: false}} =
               Destination.describe("aldeg_cas01", 100, 120, guild_id)
    end
  end
end
