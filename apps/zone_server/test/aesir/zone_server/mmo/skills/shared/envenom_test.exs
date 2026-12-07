defmodule Aesir.ZoneServer.Mmo.Skills.Shared.EnvenomTest do
  use ExUnit.Case, async: true
  import Aesir.ZoneServer.Factory, only: [build: 2]
  import Mimic

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skills.Shared.Envenom
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  setup :set_mimic_from_context
  setup :verify_on_exit!

  @tag game_mode: :renewal
  test "executes the free level-five effect directly with a typed mob source" do
    caster = build(:mob_state, instance_id: 1_000)
    payload = {{:player, 2_000}, 5}

    expect(Combat, :execute_skill_attack, fn ^caster, {:player, 2_000}, opts ->
      assert opts == [
               skill_id: 52,
               skill_level: 5,
               skill_ratio: 100,
               envenom_atk: 75,
               element: :poison,
               skip_crit: true,
               skip_range: true,
               notify_on_survive: {self(), Envenom, payload}
             ]

      :ok
    end)

    expect(StatusInterpreter, :apply_status, fn :player, 2_000, :sc_poison, params ->
      assert params == [
               val1: 5,
               duration: 18_000,
               success_rate: 30,
               caster_id: 1_000,
               source_type: :mob
             ]

      :ok
    end)

    assert {:ok, ^caster} = Envenom.execute(caster, {:player, 2_000}, 5)
    assert :ok = Envenom.deferred(payload, caster)
  end

  @tag game_mode: :pre_renewal
  test "classic executes the free level-five effect directly with a typed mob source" do
    caster = build(:mob_state, instance_id: 1_000)
    payload = {{:player, 2_000}, 5}

    expect(Combat, :execute_skill_attack, fn ^caster, {:player, 2_000}, opts ->
      assert opts == [
               skill_id: 52,
               skill_level: 5,
               skill_ratio: 100,
               envenom_atk: 75,
               element: :poison,
               skip_crit: true,
               skip_range: true,
               notify_on_survive: {self(), Envenom, payload}
             ]

      :ok
    end)

    expect(StatusInterpreter, :apply_status, fn :player, 2_000, :sc_poison, params ->
      assert params == [
               val1: 5,
               duration: 60_000,
               success_rate: 30,
               caster_id: 1_000,
               source_type: :mob
             ]

      :ok
    end)

    assert {:ok, ^caster} = Envenom.execute(caster, {:player, 2_000}, 5)
    assert :ok = Envenom.deferred(payload, caster)
  end

  @tag game_mode: :renewal
  test "notifies the caster's session and leaves Poison immunity to status application" do
    session = start_supervised!({Agent, fn -> nil end})
    caster = build(:homunculus_state, world_gid: 3_000, owner_session_pid: session)
    payload = {{:mob, 4_000}, 5}

    expect(Combat, :execute_skill_attack, fn ^caster, {:mob, 4_000}, opts ->
      assert opts[:notify_on_survive] == {session, Envenom, payload}
      :ok
    end)

    expect(StatusInterpreter, :apply_status, fn :mob, 4_000, :sc_poison, params ->
      assert params == [
               val1: 5,
               duration: 18_000,
               success_rate: 30,
               caster_id: 3_000,
               source_type: :homunculus
             ]

      {:error, :immune}
    end)

    assert {:ok, ^caster} = Envenom.execute(caster, {:mob, 4_000}, 5)
    assert :ok = Envenom.deferred(payload, caster)
  end

  test "a Poison that does not take reports the failure to a player caster" do
    caster = %PlayerState{character_id: 3_001, map_name: "prontera", x: 1, y: 1}

    stub(StatusInterpreter, :apply_status, fn :mob, 4_000, :sc_poison, _params ->
      {:error, :resisted}
    end)

    expect(SkillHandler, :report_cast_failure, fn 52, 3_001, :skill_failed -> :ok end)

    assert :ok = Envenom.deferred({{:mob, 4_000}, 5}, caster)
  end

  @tag game_mode: :pre_renewal
  test "classic leaves Poison immunity to the existing status application" do
    caster = build(:homunculus_state, world_gid: 3_000, owner_session_pid: self())
    payload = {{:mob, 4_000}, 5}

    expect(Combat, :execute_skill_attack, fn ^caster, {:mob, 4_000}, opts ->
      assert opts[:notify_on_survive] == {self(), Envenom, payload}
      :ok
    end)

    expect(StatusInterpreter, :apply_status, fn :mob, 4_000, :sc_poison, params ->
      assert params == [
               val1: 5,
               duration: 60_000,
               success_rate: 30,
               caster_id: 3_000,
               source_type: :homunculus
             ]

      {:error, :immune}
    end)

    assert {:ok, ^caster} = Envenom.execute(caster, {:mob, 4_000}, 5)
    assert :ok = Envenom.deferred(payload, caster)
  end
end
