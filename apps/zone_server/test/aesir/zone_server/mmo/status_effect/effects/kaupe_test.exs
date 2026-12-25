defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.KaupeTest do
  @moduledoc """
  Kaupe: its block chance and charges per level, the hits it answers, its place
  among the blockers and its single charge under concurrent hits.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.SpecialEffect
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @holder 5_410
  @melee %{dmg_type: :physical, is_short: true, skill_id: nil}
  @long %{@melee | is_short: false}
  @magic %{dmg_type: :magic, is_short: false, skill_id: 19}
  @misc %{dmg_type: :misc, is_short: false, skill_id: 129}
  @earthquake %{@magic | skill_id: 653}
  @soul_destroyer 379

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    test_pid = self()

    stub(SpecialEffect, :play, fn unit, effect, :area ->
      send(test_pid, {:effect, unit, effect})
      :ok
    end)

    mob = build(:mob_state, instance_id: @holder)
    :ok = UnitRegistry.register_unit(:mob, @holder, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, @holder, mob.x, mob.y, mob.map_name)
    :ok
  end

  test "levels 1, 2 and 3 block 33, 66 and 100% of any kind of hit, then end" do
    for {level, chance} <- [{1, 33}, {2, 66}, {3, 100}], hit <- [@melee, @long, @magic, @misc] do
      apply!(:sc_kaupe, level)

      if chance < 100 do
        seed_roll(chance + 1)
        assert absorb(hit) == {100, :hit}
        assert held?(:sc_kaupe)
        refute_received {:effect, _unit, _effect}
      end

      seed_roll(chance)
      assert absorb(hit) == {0, :hit}
      refute held?(:sc_kaupe)
      assert_received {:effect, {:mob, @holder}, :stormkick4}
      assert absorb(hit) == {100, :hit}
    end
  end

  test "a chance given by a script adds to the level's" do
    :ok =
      Interpreter.apply_status(:mob, @holder, :sc_kaupe, val1: 1, val2: 20, duration: 600_000)

    assert %{val2: 53} = StatusStorage.get_status(:mob, @holder, :sc_kaupe)
  end

  test "above level 3 it always blocks, two hits fewer than its level" do
    apply!(:sc_kaupe, 5)

    for _hit <- 1..3, do: assert(absorb(@magic) == {0, :hit})
    assert absorb(@magic) == {100, :hit}
    refute held?(:sc_kaupe)
  end

  test "two simultaneous hits on a level 3 holder block exactly one" do
    for _round <- 1..50 do
      apply!(:sc_kaupe, 3)

      results =
        1..2
        |> Enum.map(fn _ -> Task.async(fn -> absorb(@melee) end) end)
        |> Task.await_many()

      assert Enum.sort(results) == [{0, :hit}, {100, :hit}]
    end
  end

  test "simultaneous hits spend each charge of a high level once" do
    apply!(:sc_kaupe, 7)

    results =
      1..20
      |> Enum.map(fn _ -> Task.async(fn -> absorb(@melee) end) end)
      |> Task.await_many()

    assert Enum.count(results, &(&1 == {0, :hit})) == 5
    refute held?(:sc_kaupe)
  end

  test "a hit Tumbling or Parrying stops leaves Kaupe held" do
    for {first, val1, hit, roll} <- [{:sc_dodge, 1, @long, 20}, {:sc_parrying, 10, @melee, 50}] do
      apply!(:sc_kaupe, 3)
      :ok = StatusStorage.apply_status(:mob, @holder, first, val1: val1)

      seed_roll(roll)
      assert absorb(hit) == {0, :hit}
      assert held?(:sc_kaupe)

      seed_roll(roll + 1)
      assert absorb(hit) == {0, :hit}
      refute held?(:sc_kaupe)
      :ok = StatusStorage.remove_status(:mob, @holder, first)
    end
  end

  test "a hit Kaupe blocks keeps every Cicada charge" do
    apply!(:sc_utsusemi, 5)
    apply!(:sc_kaupe, 3)
    before = StatusStorage.get_status(:mob, @holder, :sc_utsusemi)

    assert absorb(@melee) == {0, :hit}
    assert StatusStorage.get_status(:mob, @holder, :sc_utsusemi) == before
    assert {0, {:evaded, _reservation}} = absorb(@melee)
  end

  test "Earthquake is blocked only on its field's first strike" do
    apply!(:sc_kaupe, 3)

    assert absorb(@earthquake) == {100, :hit}
    assert held?(:sc_kaupe)
    assert absorb(Map.put(@earthquake, :earthquake_flag?, true)) == {0, :hit}
    refute held?(:sc_kaupe)
  end

  @tag game_mode: :pre_renewal
  test "classic blocks Soul Destroyer's weapon part without ending, then ends on its INT part" do
    apply!(:sc_kaupe, 3)

    assert absorb(%{@long | skill_id: @soul_destroyer}) == {0, :hit}
    assert held?(:sc_kaupe)
    assert absorb(%{@misc | skill_id: @soul_destroyer}) == {0, :hit}
    refute held?(:sc_kaupe)
  end

  @tag game_mode: :renewal
  test "renewal ends on Soul Destroyer's weapon hit" do
    apply!(:sc_kaupe, 3)

    assert absorb(%{@long | skill_id: @soul_destroyer}) == {0, :hit}
    refute held?(:sc_kaupe)
  end

  defp apply!(status_id, level),
    do: :ok = Interpreter.apply_status(:mob, @holder, status_id, val1: level, duration: 600_000)

  defp absorb(hit), do: Interpreter.absorb_hit(:mob, @holder, 100, hit)

  defp held?(status_id), do: StatusStorage.has_status?(:mob, @holder, status_id)

  # Seeds the process RNG so the next `:rand.uniform(100)` returns `value`.
  defp seed_roll(value) do
    seed =
      Enum.find(1..100_000, fn i ->
        :rand.seed(:exsss, {i, i, i})
        :rand.uniform(100) == value
      end)

    :rand.seed(:exsss, {seed, seed, seed})
  end
end
