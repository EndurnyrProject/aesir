defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.HidingCountdownTest do
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Hiding
  alias Aesir.ZoneServer.Mmo.StatusEntry

  test "counts down and charges at the level-dependent seconds" do
    for {level, duration, expected} <- [
          {1, 30, [2, 6, 10, 14, 18, 22, 26]},
          {10, 300, Enum.to_list(1..287//13)},
          {5, 150, Enum.to_list(6..142//8)}
        ] do
      {lifetime, entry} = Hiding.resolve_duration(%StatusEntry{val1: level}, duration * 1_000)
      assert lifetime == duration * 1_000
      assert entry.val2 == duration
      assert entry.val4 == level + 3

      {result, charges} =
        Enum.reduce(1..duration, {entry.val2, []}, fn second, {left, charges} ->
          case Hiding.second(left, entry.val4) do
            {:continue, remaining, true} -> {remaining, [second | charges]}
            {:continue, remaining, false} -> {remaining, charges}
            :end -> {:end, charges}
          end
        end)

      assert result == :end
      assert Enum.reverse(charges) == expected
    end
  end

  test "rounds durations down to whole seconds, with a one second minimum" do
    assert {1_000, %{val2: 1}} = Hiding.resolve_duration(%StatusEntry{val1: 1}, 1_500)
    assert {1_000, %{val2: 1}} = Hiding.resolve_duration(%StatusEntry{val1: 1}, 500)
  end
end
