defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.CalendarTest do
  use ExUnit.Case, async: false

  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.Calendar

  test "each year starts with Moon and every fifth day also grants Star" do
    for {date, expected} <- [
          {~D[2024-01-01], [:moon]},
          {~D[2024-01-05], [:moon, :star]},
          {~D[2024-01-10], [:sun, :star]},
          {~D[2024-02-29], [:sun, :star]},
          {~D[2024-12-31], [:sun]},
          {~D[2025-01-01], [:moon]}
        ] do
      assert Enum.filter([:sun, :moon, :star], &Calendar.eligible?(&1, date)) == expected
    end
  end

  test "the day bypass applies immediately" do
    old = Application.fetch_env(:zone_server, :allow_skill_without_day)

    on_exit(fn ->
      case old do
        :error -> Application.delete_env(:zone_server, :allow_skill_without_day)
        {:ok, value} -> Application.put_env(:zone_server, :allow_skill_without_day, value)
      end
    end)

    refute Calendar.eligible?(:star, ~D[2025-01-01])
    Application.put_env(:zone_server, :allow_skill_without_day, true)
    assert Calendar.eligible?(:star, ~D[2025-01-01])
  end

  test "Miracle checks the map overlay on each attempt" do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    MapFlags.reload()
    assert Calendar.miracle_allowed?("payon")
    MapFlags.set_runtime("payon", :nosunmoonstarmiracle, true)
    refute Calendar.miracle_allowed?("payon")
    MapFlags.set_runtime("payon", :nosunmoonstarmiracle, false)
    assert Calendar.miracle_allowed?("payon")
  end

  test "Miracle and Angel use separate chance scales" do
    assert Config.sg_miracle_skill_ratio() == 1
    assert Config.sg_angel_skill_ratio() == 10
    assert Config.sg_miracle_skill_duration() == 3_600_000
  end
end
