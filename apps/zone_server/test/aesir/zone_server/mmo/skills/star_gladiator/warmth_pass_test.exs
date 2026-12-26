defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.WarmthPassTest do
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.Warmth

  test "five attempts per stationary target at twenty millisecond offsets" do
    last =
      Enum.reduce([0, 20, 40, 60, 80], Warmth.start(:monster, 10), fn offset, attempt ->
        assert {:strike, ^offset} = Warmth.next(attempt)
        Warmth.advance(attempt, :struck)
      end)

    assert Warmth.next(last) == :done

    for end_reason <- [:moved, :dead, :gone] do
      assert Warmth.start(:monster, 10) |> Warmth.advance(end_reason) |> Warmth.next() == :done
    end
  end

  test "skips cost an attempt but no SP, and happen before checking the fee" do
    draw = fn 5 ->
      send(self(), :draw)
      4
    end

    last =
      Enum.reduce(1..5, Warmth.start(:boss, 1, draw), fn _, attempt ->
        assert Warmth.next(attempt) == :skip
        assert_received :draw
        refute_received :draw
        Warmth.advance(attempt, :skipped)
      end)

    assert Warmth.next(last) == :done
    refute_received :draw
    assert Warmth.next(Warmth.start(:boss, 1, fn 5 -> 5 end)) == :expire
    first = Warmth.start(:boss, 2, fn 5 -> 5 end)
    assert Warmth.next(first) == {:strike, 0}
    assert Warmth.next(Warmth.advance(first, :struck)) == :expire
    assert Warmth.next(Warmth.start(:monster, 1)) == :expire
  end

  test "player drains never charge the caster" do
    last =
      Enum.reduce(1..5, Warmth.start(:player, 0), fn _, attempt ->
        assert Warmth.next(attempt) == :drain
        assert Warmth.drain_amount() == 10
        Warmth.advance(attempt, :drained)
      end)

    assert Warmth.next(last) == :done
  end

  test "a strike pushes two to five cells" do
    assert for(n <- 1..4, do: Warmth.push_distance(fn 4 -> n end)) == [2, 3, 4, 5]
  end
end
