defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.TrickDeadTest do
  @moduledoc false
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup

  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.TrickDead
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  setup do
    stub(UnitRegistry, :get_unit_info, fn _unit_type, unit_id ->
      {:ok,
       %{
         unit_id: unit_id,
         unit_type: :player,
         race: :human,
         element: :neutral,
         element_level: 1,
         boss_flag: false,
         size: :medium,
         stats: %{max_hp: 1_000, max_sp: 100, hp: 800, sp: 80, level: 50}
       }}
    end)

    :ok
  end

  test "stops all regeneration" do
    assert TrickDead.modifiers(%StatusEntry{}, %{}) == %{no_regen: true}
    assert :regen in TrickDead.metadata().calc_flags
  end

  describe "metadata" do
    test "is a persistent action-preventing status" do
      assert %{
               permanent: true,
               icon: :trickdead,
               properties: properties
             } = TrickDead.metadata()

      assert :prevents_movement in properties
      assert :prevents_skills in properties
      assert :prevents_attack in properties
    end

    test "exempts NV_TRICKDEAD from its own skill prevention" do
      assert TrickDead.metadata().allow_skills == [143]
    end

    test "is cleared by a cross-map warp" do
      assert TrickDead.metadata().remove_on_map_change
    end
  end

  describe "apply / toggle" do
    test "apply_status stores entry with nil expires_at" do
      :ok = Interpreter.apply_status(:player, 10, :sc_trickdead)

      assert %{expires_at: nil} = StatusStorage.get_status(:player, 10, :sc_trickdead)
    end

    test "toggle_status applies then removes" do
      assert {:ok, :applied} = Interpreter.toggle_status(:player, 11, :sc_trickdead)
      assert StatusStorage.has_status?(:player, 11, :sc_trickdead)

      assert {:ok, :removed} = Interpreter.toggle_status(:player, 11, :sc_trickdead)
      refute StatusStorage.has_status?(:player, 11, :sc_trickdead)
    end
  end

  describe "skill damage" do
    @bash 5

    test "a skill hit on a player playing dead is not calculated" do
      attacker = %{unit_type: :mob, unit_id: 20}
      :ok = StatusStorage.apply_status(:player, 12, :sc_trickdead, [])

      assert Interpreter.authorize_skill_damage(
               attacker,
               %{unit_type: :player, unit_id: 12},
               @bash
             ) ==
               :suppressed

      assert Interpreter.authorize_skill_damage(
               attacker,
               %{unit_type: :player, unit_id: 13},
               @bash
             ) ==
               :ok
    end
  end
end
