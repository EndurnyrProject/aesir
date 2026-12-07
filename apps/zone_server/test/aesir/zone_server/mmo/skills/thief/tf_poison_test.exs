defmodule Aesir.ZoneServer.Mmo.Skills.Thief.TfPoisonTest do
  use ExUnit.Case, async: true
  import Mimic

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Shared.Envenom
  alias Aesir.ZoneServer.Mmo.Skills.Thief.TfPoison
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  @target_id 2000

  defp caster, do: %PlayerState{character_id: 1000}

  setup do
    stub(UnitRegistry, :unit_exists?, fn :mob, @target_id -> true end)
    :ok
  end

  defp definition do
    {:ok, definition} = Catalog.by_id(52)
    definition
  end

  test "cast/4 hits with 100% ratio, poison element, +15*level Envenom ATK, no crit" do
    caster = caster()

    expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
      assert opts[:skill_id] == definition().id
      assert opts[:skill_level] == 6
      assert opts[:skill_ratio] == 100
      assert opts[:envenom_atk] == 15 * 6
      assert opts[:element] == :poison
      assert opts[:skip_crit] == true
      assert opts[:notify_on_survive] == {self(), Envenom, {{:mob, @target_id}, 6}}
      :ok
    end)

    assert {:ok, ^caster} = TfPoison.cast(caster, {:unit, @target_id}, 6, definition())
  end

  @tag game_mode: :renewal
  test "applies sc_poison for 18000ms with the source chance" do
    caster = caster()

    expect_notice(caster, {{:mob, @target_id}, 6})

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_poison, params ->
      assert params == [
               val1: 6,
               duration: 18_000,
               success_rate: 34,
               caster_id: 1_000,
               source_type: :player
             ]

      :ok
    end)

    assert {:ok, ^caster} = TfPoison.cast(caster, {:unit, @target_id}, 6, definition())
    assert :ok = Envenom.deferred({{:mob, @target_id}, 6}, caster)
  end

  @tag game_mode: :pre_renewal
  test "classic applies sc_poison for 60000ms with the source chance" do
    caster = caster()

    expect_notice(caster, {{:mob, @target_id}, 6})

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_poison, params ->
      assert params == [
               val1: 6,
               duration: 60_000,
               success_rate: 34,
               caster_id: 1_000,
               source_type: :player
             ]

      :ok
    end)

    assert {:ok, ^caster} = TfPoison.cast(caster, {:unit, @target_id}, 6, definition())
    assert :ok = Envenom.deferred({{:mob, @target_id}, 6}, caster)
  end

  test "forwards the level-one poison chance to the status defense" do
    caster = caster()

    expect_notice(caster, {{:mob, @target_id}, 1})

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_poison, params ->
      assert params[:success_rate] == 14
      {:error, :resisted}
    end)

    assert {:ok, ^caster} = TfPoison.cast(caster, {:unit, @target_id}, 1, definition())
    assert :ok = Envenom.deferred({{:mob, @target_id}, 1}, caster)
  end

  test "applies sc_poison to a player target when the mob lookup misses" do
    caster = caster()

    expect_notice(caster, {{:player, @target_id}, 10})
    stub(UnitRegistry, :unit_exists?, fn :mob, @target_id -> false end)

    expect(StatusInterpreter, :apply_status, fn :player, @target_id, :sc_poison, _params ->
      :ok
    end)

    assert {:ok, ^caster} = TfPoison.cast(caster, {:unit, @target_id}, 10, definition())
    assert :ok = Envenom.deferred({{:player, @target_id}, 10}, caster)
  end

  test "the cast returns {:ok, caster} without applying sc_poison before the notice" do
    caster = caster()

    expect_notice(caster, {{:mob, @target_id}, 10})

    reject(&StatusInterpreter.apply_status/4)

    assert {:ok, ^caster} = TfPoison.cast(caster, {:unit, @target_id}, 10, definition())
  end

  test "propagates an attack error without rolling poison" do
    caster = caster()

    stub(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
      assert opts[:notify_on_survive] == {self(), Envenom, {{:mob, @target_id}, 6}}
      {:error, :target_out_of_range}
    end)

    reject(&StatusInterpreter.apply_status/4)

    assert {:error, :target_out_of_range} =
             TfPoison.cast(caster, {:unit, @target_id}, 6, definition())
  end

  defp expect_notice(caster, payload) do
    expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
      assert opts[:notify_on_survive] == {self(), Envenom, payload}
      :ok
    end)
  end
end
