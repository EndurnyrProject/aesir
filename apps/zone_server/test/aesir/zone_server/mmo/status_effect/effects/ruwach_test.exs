defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.RuwachTest do
  use ExUnit.Case, async: true

  import Aesir.ZoneServer.Factory

  import Mimic

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Ruwach
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  setup do
    stub(UnitRegistry, :get_unit, fn :player, player_id ->
      state = %PlayerState{
        character_id: player_id,
        action_state: :idle,
        stats: %{current_state: %{hp: 1}}
      }

      {:ok, {PlayerState, state, self()}}
    end)

    :ok
  end

  @caster {:player, 1000}
  @caster_pos {:ok, {150, 150, "prontera"}}

  defp entry, do: build(:status_entry, type: :sc_ruwach, val1: 1)

  # Player 2000 hides; player 3000 is a visible enemy.
  defp stub_pulse do
    test_pid = self()
    stub(SpatialIndex, :get_unit_position, fn :player, 1000 -> @caster_pos end)
    stub_hidden([2000])

    stub(Combat, :resolve_combatant, fn 1000 -> {:ok, %{unit_id: 1000}} end)

    stub(Combat, :splash_targets, fn "prontera", {150, 150}, 2, 1000 ->
      [{:player, 2000}, {:player, 3000}]
    end)

    stub(Combat, :apply_skill_unit_damage, fn %{unit_id: 1000},
                                              type,
                                              id,
                                              24,
                                              1,
                                              :holy,
                                              145,
                                              [delivery: :direct] ->
      send(test_pid, {:hit, type, id})
      :ok
    end)
  end

  defp stub_hidden(hidden_ids) do
    test_pid = self()
    hiding = build(:status_entry, type: :sc_hiding)

    stub(StatusStorage, :get_status, fn :player, id, status ->
      if id in hidden_ids and status == :sc_hiding, do: hiding
    end)

    stub(StatusInterpreter, :remove_status_if_current, fn :player, id, :sc_hiding, ^hiding ->
      send(test_pid, {:revealed, {:player, id}})
      true
    end)
  end

  describe "metadata" do
    test "is a 10s buff that ticks every 500ms with the ruwach sprite option" do
      assert :sc_ruwach = Ruwach.id()

      assert %{properties: [:buff], duration: 10_000, tick_interval: 500, option: :ruwach} =
               Ruwach.metadata()
    end
  end

  describe "on_apply/3 - first pulse" do
    test "reveals concealed units and deals a holy splash, excluding the caster" do
      stub(SpatialIndex, :get_all_units_in_range, fn "prontera", 150, 150, 2 ->
        [{:player, 1000}, {:player, 2000}, {:player, 3000}]
      end)

      stub_pulse()
      stub_hidden([1000, 2000])

      assert {:ok, %StatusEntry{}} = Ruwach.on_apply(@caster, entry(), %{target_id: 1000})

      assert_received {:revealed, {:player, 2000}}
      refute_received {:revealed, {:player, 1000}}
      assert_received {:hit, :player, 2000}
      refute_received {:hit, :player, 3000}
    end
  end

  test "a restored Ruwach waits for its next tick to pulse" do
    reject(&SpatialIndex.get_unit_position/2)

    assert {:ok, %StatusEntry{}} =
             Ruwach.on_apply(@caster, entry(), %{target_id: 1000, loaded: true})
  end

  describe "on_tick/3 - recurring pulse" do
    test "reveals concealed units and deals a holy splash on each tick" do
      stub(SpatialIndex, :get_all_units_in_range, fn "prontera", 150, 150, 2 ->
        [{:player, 2000}, {:player, 3000}]
      end)

      stub_pulse()

      assert {:ok, %StatusEntry{}} = Ruwach.on_tick(@caster, entry(), %{target_id: 1000})

      assert_received {:revealed, {:player, 2000}}
      assert_received {:hit, :player, 2000}
      refute_received {:hit, :player, 3000}
    end
  end

  describe "missing caster" do
    test "is a safe no-op when the caster position cannot be resolved" do
      stub_pulse()
      stub(SpatialIndex, :get_unit_position, fn :player, 1000 -> {:error, :not_found} end)

      stub(SpatialIndex, :get_all_units_in_range, fn "prontera", 150, 150, 2 ->
        [{:player, 2000}]
      end)

      assert {:ok, %StatusEntry{}} = Ruwach.on_apply(@caster, entry(), %{target_id: 1000})
      assert {:ok, %StatusEntry{}} = Ruwach.on_tick(@caster, entry(), %{target_id: 1000})

      refute_received {:revealed, _}
      refute_received {:hit, _, _}
    end

    test "still reveals but skips the splash when the caster combatant is gone" do
      stub(SpatialIndex, :get_unit_position, fn :player, 1000 -> @caster_pos end)

      stub(SpatialIndex, :get_all_units_in_range, fn "prontera", 150, 150, 2 ->
        [{:player, 2000}]
      end)

      stub_hidden([2000])
      expect(Combat, :resolve_combatant, fn 1000 -> {:error, :not_found} end)
      reject(&Combat.splash_targets/4)
      reject(&Combat.apply_skill_unit_damage/8)

      assert {:ok, %StatusEntry{}} = Ruwach.on_apply(@caster, entry(), %{target_id: 1000})
      assert_received {:revealed, {:player, 2000}}
    end
  end

  test "does not reveal a corpse" do
    corpse = %PlayerState{
      character_id: 2000,
      action_state: :dead,
      stats: %{current_state: %{hp: 0}}
    }

    stub_pulse()

    stub(SpatialIndex, :get_all_units_in_range, fn "prontera", 150, 150, 2 ->
      [{:player, 2000}]
    end)

    stub(UnitRegistry, :get_unit, fn :player, 2000 -> {:ok, {PlayerState, corpse, self()}} end)

    assert {:ok, %StatusEntry{}} = Ruwach.on_apply(@caster, entry(), %{target_id: 1000})

    refute_received {:revealed, {:player, 2000}}
    refute_received {:hit, :player, 2000}
  end
end
