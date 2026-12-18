defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.RevealPulseTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.StatusTickManager
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  for status <- [:sc_sight, :sc_ruwach] do
    test "#{status} first reveals at 20 ms and repeats every 20 ms" do
      status = unquote(status)
      Process.put({StatusTickManager, :server}, self())

      for {id, x} <- [{1_001, 50}, {1_002, 51}] do
        player = build(:player_state, character_id: id, stats: %{combat_stats: %CombatStats{}})
        :ok = UnitRegistry.register_player(player, self())
        :ok = SpatialIndex.add_unit(:player, id, x, 50, "prontera")
      end

      :ok = StatusStorage.apply_status(:player, 1_002, :sc_hiding, duration: 30_000)
      assert :ok = Interpreter.apply_status(:player, 1_001, status, caster_id: 1_001)
      assert StatusStorage.has_status?(:player, 1_002, :sc_hiding)

      aura = StatusStorage.get_status(:player, 1_001, status)
      assert aura.next_tick_at == aura.started_at + 20
      assert aura.tick == 20
      assert aura.expires_at == aura.started_at + 10_000

      assert :ok = Interpreter.process_tick(:player, 1_001, status)
      refute StatusStorage.has_status?(:player, 1_002, :sc_hiding)

      :ok = StatusStorage.apply_status(:player, 1_002, :sc_cloaking, duration: 30_000)
      assert :ok = Interpreter.process_tick(:player, 1_001, status)
      refute StatusStorage.has_status?(:player, 1_002, :sc_cloaking)
    end
  end
end
