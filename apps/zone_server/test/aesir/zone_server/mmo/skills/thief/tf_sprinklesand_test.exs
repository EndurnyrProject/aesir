defmodule Aesir.ZoneServer.Mmo.Skills.Thief.TfSprinklesandTest do
  use ExUnit.Case, async: true
  import Mimic

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Thief.TfSprinklesand
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  @target_id 2000

  defp caster, do: %{character_id: 1000}

  setup do
    stub(UnitRegistry, :unit_exists?, fn :mob, @target_id -> true end)
    :ok
  end

  defp definition do
    {:ok, definition} = Catalog.by_id(149)
    definition
  end

  test "cast/4 hits with a 130% ratio, earth element, no crit" do
    caster = caster()

    expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
      assert opts[:skill_id] == definition().id
      assert opts[:skill_level] == 1
      assert opts[:skill_ratio] == 130
      assert opts[:element] == :earth
      assert opts[:skip_crit] == true
      assert opts[:notify_on_survive] == {self(), TfSprinklesand, {{:mob, @target_id}, 1}}
      :ok
    end)

    assert {:ok, ^caster} = TfSprinklesand.cast(caster, {:unit, @target_id}, 1, definition())
  end

  @tag game_mode: :renewal
  test "applies sc_blind for 18000ms with the 20% source chance" do
    caster = caster()

    expect_notice(caster, {{:mob, @target_id}, 1})

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_blind, params ->
      assert params[:val1] == 1
      assert params[:duration] == 18_000
      assert params[:success_rate] == 20
      :ok
    end)

    assert {:ok, ^caster} = TfSprinklesand.cast(caster, {:unit, @target_id}, 1, definition())
    assert :ok = TfSprinklesand.deferred({{:mob, @target_id}, 1}, caster)
  end

  @tag game_mode: :pre_renewal
  test "classic applies sc_blind for 30000ms with the 20% source chance" do
    caster = caster()

    expect_notice(caster, {{:mob, @target_id}, 1})

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_blind, params ->
      assert params[:val1] == 1
      assert params[:duration] == 30_000
      assert params[:success_rate] == 20
      :ok
    end)

    assert {:ok, ^caster} = TfSprinklesand.cast(caster, {:unit, @target_id}, 1, definition())
    assert :ok = TfSprinklesand.deferred({{:mob, @target_id}, 1}, caster)
  end

  test "forwards the 20 percent blind chance to the status defense" do
    caster = caster()

    expect_notice(caster, {{:mob, @target_id}, 1})

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_blind, params ->
      assert params[:success_rate] == 20
      {:error, :resisted}
    end)

    assert {:ok, ^caster} = TfSprinklesand.cast(caster, {:unit, @target_id}, 1, definition())
    assert :ok = TfSprinklesand.deferred({{:mob, @target_id}, 1}, caster)
  end

  test "the cast returns {:ok, caster} without applying sc_blind before the notice" do
    caster = caster()

    expect_notice(caster, {{:mob, @target_id}, 1})

    reject(&StatusInterpreter.apply_status/4)

    assert {:ok, ^caster} = TfSprinklesand.cast(caster, {:unit, @target_id}, 1, definition())
  end

  test "propagates an attack error without rolling blind" do
    caster = caster()

    stub(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
      assert opts[:notify_on_survive] == {self(), TfSprinklesand, {{:mob, @target_id}, 1}}
      {:error, :target_out_of_range}
    end)

    reject(&StatusInterpreter.apply_status/4)

    assert {:error, :target_out_of_range} =
             TfSprinklesand.cast(caster, {:unit, @target_id}, 1, definition())
  end

  defp expect_notice(caster, payload) do
    expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
      assert opts[:notify_on_survive] == {self(), TfSprinklesand, payload}
      :ok
    end)
  end
end
