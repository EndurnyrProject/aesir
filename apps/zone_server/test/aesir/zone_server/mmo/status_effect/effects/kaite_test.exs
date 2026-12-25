defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.KaiteTest do
  @moduledoc """
  Kaite: its charges per level and how they are claimed, its exclusion with
  Assumptio and the melee damage its renewal holder takes. What it reflects is
  in `KaiteReflectionTest`.
  """
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Kaite
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @holder 5_420
  @melee %{dmg_type: :physical, is_short: true, skill_id: nil}
  @short_misc %{dmg_type: :misc, is_short: true, skill_id: 116}
  @ranged %{@melee | is_short: false}
  @ranged_misc %{@short_misc | is_short: false}
  @magic %{dmg_type: :magic, is_short: false, skill_id: 19}
  @short_magic %{@magic | is_short: true}

  setup :setup_ets_tables

  setup do
    mob = build(:mob_state, instance_id: @holder)
    :ok = UnitRegistry.register_unit(:mob, @holder, MobState, mob, self())
  end

  test "levels 1 to 4 hold one charge and levels 5 to 7 two, the last one ending it" do
    for {levels, charges} <- [{1..4, 1}, {5..7, 2}], level <- levels do
      apply!(:sc_kaite, level)

      for _charge <- 1..charges do
        assert held?(:sc_kaite)
        assert Kaite.claim_charge({:mob, @holder})
      end

      refute held?(:sc_kaite)
      refute Kaite.claim_charge({:mob, @holder})
    end
  end

  test "casting it again restores its charges" do
    apply!(:sc_kaite, 5)
    assert Kaite.claim_charge({:mob, @holder})
    apply!(:sc_kaite, 5)

    assert Kaite.claim_charge({:mob, @holder})
    assert Kaite.claim_charge({:mob, @holder})
    refute Kaite.claim_charge({:mob, @holder})
  end

  test "simultaneous claims never share a charge" do
    for _round <- 1..50 do
      apply!(:sc_kaite, 7)

      claims =
        1..4
        |> Enum.map(fn _ -> Task.async(fn -> Kaite.claim_charge({:mob, @holder}) end) end)
        |> Task.await_many()

      assert Enum.count(claims, & &1) == 2
      refute held?(:sc_kaite)
    end
  end

  test "Kaite and Assumptio end each other" do
    apply!(:sc_assumptio, 5)
    apply!(:sc_kaite, 7)
    refute held?(:sc_assumptio)

    apply!(:sc_assumptio, 5)
    refute held?(:sc_kaite)
  end

  test "short weapon and misc hits deal four times the damage in renewal, before what else raises it" do
    # 101 x 4 = 404, then Raid adds 121 (30% truncated): 525. Raid first would
    # give 131 x 4 = 524. Classic has neither, nor any Raid step.
    expected = if GameMode.mode() == :renewal, do: 525, else: 101

    for hit <- [@melee, @short_misc] do
      apply!(:sc_kaite, 7)
      :ok = StatusStorage.apply_status(:mob, @holder, :sc_raid)
      assert Interpreter.absorb_damage(:mob, @holder, 101, hit) == expected
      assert %{val2: 2} = StatusStorage.get_status(:mob, @holder, :sc_kaite)
    end
  end

  test "Lex Aeterna doubles what Kaite already raised" do
    apply!(:sc_kaite, 1)
    apply!(:sc_aeterna, 1)

    # 101 x 4 x 2 and 101 x 2.
    expected = if GameMode.mode() == :renewal, do: 808, else: 202
    assert Interpreter.absorb_damage(:mob, @holder, 101, @melee) == expected
    refute held?(:sc_aeterna)
    assert [:sc_kaite, :sc_aeterna | _later] = Interpreter.absorb_stages()
  end

  test "a ranged or magic hit is not raised" do
    apply!(:sc_kaite, 1)

    for hit <- [@ranged, @ranged_misc, @magic, @short_magic],
        do: assert(Interpreter.absorb_damage(:mob, @holder, 101, hit) == 101)
  end

  defp apply!(status_id, level),
    do:
      :ok =
        Interpreter.apply_status(:mob, @holder, status_id,
          val1: level,
          duration: 600_000,
          bypass_resistance: true
        )

  defp held?(status_id), do: StatusStorage.has_status?(:mob, @holder, status_id)
end
