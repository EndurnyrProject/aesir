defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.HidingLateTickTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.StatusTickManager
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  defmodule Payer do
    use GenServer

    def start_link(_opts), do: GenServer.start_link(__MODULE__, 0)
    @impl true
    def init(count), do: {:ok, count}
    @impl true
    def handle_cast(_message, count), do: {:noreply, count}
    @impl true
    def handle_call({:unit, {:try_consume_sp, 1}}, _from, count),
      do: {:reply, :ok, count + 1}
  end

  setup :setup_ets_tables

  test "a delayed tick preserves the remaining countdown and upkeep" do
    {:ok, payer} = start_supervised(Payer)
    player = build(:player_state, character_id: 105, stats: %{combat_stats: %CombatStats{}})
    :ok = UnitRegistry.register_player(player, payer)

    :ok =
      Interpreter.apply_status(:player, 105, :sc_hiding,
        val1: 1,
        duration: 30_000,
        owner_refresh: :defer
      )

    now = System.monotonic_time(:millisecond)

    :ok =
      StatusStorage.update_status(:player, 105, :sc_hiding, fn entry ->
        %{entry | val2: 6, next_tick_at: now - 4_500, expires_at: now + 500}
      end)

    {:noreply, state} = StatusTickManager.handle_info(:tick, %StatusTickManager.State{})

    assert %{val2: 5, expires_at: expires_at, next_tick_at: next_tick} =
             StatusStorage.get_status(:player, 105, :sc_hiding)

    assert expires_at >= now + 6_000
    assert next_tick >= now + 1_000
    assert {ref, generation, ^next_tick} = state.timers[{:player, 105, :sc_hiding}]

    key = {:player, 105, :sc_hiding}
    original_expiry = now + 500
    state = %StatusTickManager.State{timers: %{key => {ref, generation, original_expiry}}}

    {:noreply, _} =
      StatusTickManager.handle_info({:status_timer, key, generation, original_expiry}, state)

    assert %{val2: 5} = StatusStorage.get_status(:player, 105, :sc_hiding)

    for remaining <- 4..1//-1 do
      :ok =
        StatusStorage.update_status(:player, 105, :sc_hiding, fn entry ->
          %{entry | next_tick_at: System.monotonic_time(:millisecond) - 1}
        end)

      {:noreply, _} = StatusTickManager.handle_info(:tick, %StatusTickManager.State{})
      assert %{val2: ^remaining} = StatusStorage.get_status(:player, 105, :sc_hiding)
    end

    assert :sys.get_state(payer) == 1

    :ok =
      StatusStorage.update_status(:player, 105, :sc_hiding, fn entry ->
        %{entry | next_tick_at: System.monotonic_time(:millisecond) - 1}
      end)

    {:noreply, _} = StatusTickManager.handle_info(:tick, %StatusTickManager.State{})
    refute StatusStorage.has_status?(:player, 105, :sc_hiding)
  end
end
