defmodule Aesir.ZoneServer.Map.InlandSmallMapRegressionTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup

  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapData

  setup :setup_ets_tables

  test "a small map samples the swapped inland range and filters edge cells" do
    :ets.insert(EtsTable.table_for(:map_cache), {"small", MapData.new("small", 30, 40)})
    assert {:ok, {x, y}} = Cell.random_traversable_inland("small")
    assert x in 14..15
    assert y in 15..24

    :ets.insert(EtsTable.table_for(:map_cache), {"tiny", MapData.new("tiny", 6, 6)})
    assert :error = Cell.random_traversable_inland("tiny")
  end
end
