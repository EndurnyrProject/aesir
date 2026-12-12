defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.HidingLifecycleTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Thief.TfHiding
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Hiding
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  defmodule Payer do
    use GenServer

    alias Aesir.ZoneServer.Mmo.StatusEffect.Upkeep

    def start_link({player_id, sp}), do: GenServer.start_link(__MODULE__, {player_id, sp})
    @impl true
    def init(state), do: {:ok, state}
    @impl true
    def handle_cast({:unit, {:status_upkeep, status_id, generation, cost}}, {id, sp}) do
      case Upkeep.settle(id, status_id, generation, cost, sp) do
        {:paid, sp_left} -> {:noreply, {id, sp_left}}
        _unpaid_or_stale -> {:noreply, {id, sp}}
      end
    end

    def handle_cast(_message, state), do: {:noreply, state}
  end

  setup :setup_ets_tables

  test "sp exhaustion ends hiding on the fourth charge" do
    {:ok, pid} = start_supervised({Payer, {102, 3}})
    player = build(:player_state, character_id: 102, stats: %{combat_stats: %CombatStats{}})
    :ok = UnitRegistry.register_player(player, pid)

    :ok =
      Interpreter.apply_status(:player, 102, :sc_hiding,
        val1: 1,
        duration: 30_000,
        owner_refresh: :defer
      )

    for second <- 1..13 do
      assert :ok = Interpreter.process_tick(:player, 102, :sc_hiding)
      assert %{val2: remaining} = StatusStorage.get_status(:player, 102, :sc_hiding)
      assert remaining == 30 - second
      assert :sys.get_state(pid) == {102, 3 - Enum.count([2, 6, 10], &(&1 <= second))}
    end

    assert :ok = Interpreter.process_tick(:player, 102, :sc_hiding)
    assert {102, 0} = :sys.get_state(pid)
    refute StatusStorage.has_status?(:player, 102, :sc_hiding)
  end

  test "refresh does not prevent hiding and logout ends it" do
    player = build(:player_state, character_id: 103, stats: %{combat_stats: %CombatStats{}})
    :ok = UnitRegistry.register_player(player, self())
    :ok = StatusStorage.apply_status(:player, 103, :sc_refresh, duration: 30_000)

    :ok =
      Interpreter.apply_status(:player, 103, :sc_hiding,
        val1: 5,
        duration: 150_000,
        owner_refresh: :defer
      )

    assert %{val1: 5, val2: 150, val4: 8} = StatusStorage.get_status(:player, 103, :sc_hiding)

    :ok = Interpreter.end_unsaved_statuses(:player, 103)
    refute StatusStorage.has_status?(:player, 103, :sc_hiding)
  end

  test "casting Hiding stores the caster and skill level" do
    player = build(:player_state, character_id: 104, stats: %{combat_stats: %CombatStats{}})
    :ok = UnitRegistry.register_player(player, self())

    {:ok, definition} = Catalog.by_id(51)

    assert {:ok, ^player} = TfHiding.cast(player, :self, 5, definition)

    assert %{val1: 5, val2: 150, val4: 8, source_id: 104} =
             StatusStorage.get_status(:player, 104, :sc_hiding)
  end

  test "mobs count down without paying sp" do
    entry = %StatusEntry{val2: 2, val4: 4}
    assert {:ok, entry} = Hiding.on_tick({:mob, 1}, entry, %{})
    assert entry.val2 == 1
    assert :remove = Hiding.on_tick({:mob, 1}, entry, %{})
  end
end
