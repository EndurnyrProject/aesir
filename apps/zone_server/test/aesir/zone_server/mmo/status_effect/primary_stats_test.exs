defmodule Aesir.ZoneServer.Mmo.StatusEffect.PrimaryStatsTest do
  use ExUnit.Case, async: true

  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.StatusEffect.PrimaryStats

  test "undead Blessing halves STR after Spurt and Chase Walk" do
    held =
      held([
        status(:sc_spurt, val1: 1),
        status(:sc_chasewalk2, val1: 3),
        status(:sc_blessing, val1: 10, val2: 0)
      ])

    assert PrimaryStats.calculate(:str, 40, held, GameMode.mode()) == 27
  end

  test "Suiton lowers AGI only when it carries its penalty" do
    penalized = held([status(:sc_suiton, val1: 5, val2: 5, val3: 50)])
    spared = held([status(:sc_suiton, val1: 5, val2: 0, val3: 0)])

    assert PrimaryStats.calculate(:agi, 30, penalized, GameMode.mode()) == 25
    assert PrimaryStats.calculate(:agi, 30, spared, GameMode.mode()) == 30
  end

  defp held(statuses), do: Map.new(statuses, &{&1.type, &1})

  defp status(type, vals),
    do: build(:status_entry, [type: type, val1: 0, val2: 0, val3: 0, val4: 0] ++ vals)
end
