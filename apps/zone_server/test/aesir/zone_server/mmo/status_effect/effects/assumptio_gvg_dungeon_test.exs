defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.AssumptioGvgDungeonTest do
  use ExUnit.Case, async: false

  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Assumptio
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Unit.SpatialIndex

  setup :setup_ets

  defp setup_ets(_) do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    :ok = MapFlags.reload()
    :ok
  end

  @tag game_mode: :pre_renewal
  test "reduces damage to two thirds in a guild dungeon" do
    :ok = MapFlags.set_runtime("assumptio_dungeon", :gvg_dungeon, true)
    :ok = SpatialIndex.add_player(12_001, 10, 10, "assumptio_dungeon")
    entry = %StatusEntry{type: :sc_assumptio, val1: 5}

    assert {:ok, 66, ^entry} =
             Assumptio.absorb_damage({:player, 12_001}, entry, %{damage: 100}, %{})
  end
end
