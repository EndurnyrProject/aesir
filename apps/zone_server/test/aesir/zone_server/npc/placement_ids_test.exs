defmodule Aesir.ZoneServer.Npc.PlacementIdsTest do
  use ExUnit.Case, async: true
  alias Aesir.ZoneServer.Npc.PlacementIds

  @bases [script: 0x5000_0000, shop: 0x4800_0000, warp: 0x4000_0000]

  test "probing skips reserved and assigned offsets across wrap" do
    for {kind, base} <- @bases do
      last = base + 0x07FF_FFFF

      assert PlacementIds.assign(kind, [last, last, last, base, base]) ==
               {:ok, [last, base + 1, base + 2, base, base + 3]}
    end

    assert PlacementIds.allocate(0..2, [1, 1, 1, 1]) == {:error, :exhausted}
  end

  test "noncolliders and empty catalogs are unchanged" do
    for {kind, base} <- @bases, ids <- [[], [base + 9, base, base + 1]] do
      assert PlacementIds.assign(kind, ids) == {:ok, ids}
    end
  end
end
