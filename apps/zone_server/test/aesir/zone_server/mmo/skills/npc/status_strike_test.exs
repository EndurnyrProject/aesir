defmodule Aesir.ZoneServer.Mmo.Skills.Npc.StatusStrikeTest do
  @moduledoc """
  Coverage for the shared `cast/5` body behind every NPC status-attack skill
  module (`NPC_STUNATTACK`, `NPC_POISON`, ...): the attack, the status rider
  delivered on the survival notice, and the mob-caster range widening to
  `max(attack_range, skill_range)`.
  """

  use ExUnit.Case, async: true
  import Mimic

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.MobManagement.MobDefinition
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn.SpawnArea
  alias Aesir.ZoneServer.Mmo.Skills.Npc.StatusStrike
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  @caster_id 5001
  @target_id 2000
  @map "prontera"

  defp definition(element \\ :poison) do
    %{id: 176, element: element, duration: List.duplicate(18_000, 10)}
  end

  defp mob_caster(attack_range \\ 1, skill_range \\ 9) do
    mob_data = %MobDefinition{
      id: 1002,
      aegis_name: "TEST_CASTER",
      name: "Test Caster",
      level: 25,
      hp: 1000,
      sp: 0,
      stats: %{str: 40, agi: 30, vit: 50, int: 20, dex: 35, luk: 15},
      atk: 50,
      matk: 60,
      def: 25,
      mdef: 10,
      attack_range: attack_range,
      skill_range: skill_range,
      chase_range: 12,
      walk_speed: 200,
      attack_delay: 1200,
      attack_motion: 500,
      client_attack_motion: 400,
      damage_motion: 300,
      element: {:neutral, 1},
      race: :formless,
      size: :medium
    }

    spawn_ref = %MobSpawn{
      mob: 1002,
      amount: 1,
      respawn_time: 5000,
      spawn_area: %SpawnArea{x: 100, y: 100}
    }

    MobState.new(@caster_id, mob_data, spawn_ref, @map, 100, 100)
  end

  test "hits with 100% weapon ratio and a 20% hit bonus, then rolls 20% per level for the skill's duration" do
    caster = mob_caster()
    definition = definition()
    payload = {@target_id, 4, definition, :sc_poison}

    expect(Combat, :execute_skill_attack, fn passed_caster, @target_id, opts ->
      assert passed_caster.mob_data.attack_range == 9
      assert opts[:skill_id] == 176
      assert opts[:skill_level] == 4
      assert opts[:skill_ratio] == 100
      assert opts[:element] == :poison
      assert opts[:skip_crit] == true
      assert opts[:hit_rate_bonus_pct] == 20
      assert opts[:notify_on_survive] == {self(), StatusStrike, payload}
      :ok
    end)

    stub(UnitRegistry, :unit_exists?, fn :mob, @target_id -> true end)

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_poison, opts ->
      assert opts[:val1] == 4
      assert opts[:success_rate] == 80
      assert opts[:duration] == 18_000
      assert opts[:caster_id] == @caster_id
      assert opts[:source_id] == @caster_id
      assert opts[:source_type] == :mob
      :ok
    end)

    assert {:ok, ^caster} = StatusStrike.cast(caster, @target_id, 4, definition, :sc_poison)
    assert :ok = StatusStrike.deferred(payload, caster)
  end

  test "preserves a typed Homunculus target for damage and status delivery" do
    caster = mob_caster()
    target_ref = {:homunculus, 1_500_001}
    definition = definition()
    payload = {target_ref, 1, definition, :sc_poison}

    expect(Combat, :execute_skill_attack, fn _caster, ^target_ref, opts ->
      assert opts[:notify_on_survive] == {self(), StatusStrike, payload}
      :ok
    end)

    reject(&UnitRegistry.unit_exists?/2)

    expect(StatusInterpreter, :apply_status, fn :homunculus, 1_500_001, :sc_poison, opts ->
      assert opts[:source_type] == :mob
      :ok
    end)

    assert {:ok, ^caster} = StatusStrike.cast(caster, target_ref, 1, definition, :sc_poison)
    assert :ok = StatusStrike.deferred(payload, caster)
  end

  test "widens a mob caster's attack range only up to its skill range" do
    caster = mob_caster(12, 9)
    definition = definition()
    payload = {@target_id, 1, definition, :sc_poison}

    expect(Combat, :execute_skill_attack, fn passed_caster, @target_id, opts ->
      assert passed_caster.mob_data.attack_range == 12
      assert opts[:notify_on_survive] == {self(), StatusStrike, payload}
      :ok
    end)

    assert {:ok, ^caster} = StatusStrike.cast(caster, @target_id, 1, definition, :sc_poison)
  end

  test "the cast returns {:ok, caster} without applying the status before the notice" do
    caster = mob_caster()
    definition = definition()
    payload = {@target_id, 5, definition, :sc_stun}

    expect(Combat, :execute_skill_attack, fn _caster, @target_id, opts ->
      assert opts[:notify_on_survive] == {self(), StatusStrike, payload}
      :ok
    end)

    reject(&StatusInterpreter.apply_status/4)

    assert {:ok, ^caster} = StatusStrike.cast(caster, @target_id, 5, definition, :sc_stun)
  end

  test "propagates a Combat error without applying the status" do
    caster = mob_caster()
    definition = definition()
    payload = {@target_id, 5, definition, :sc_stun}

    expect(Combat, :execute_skill_attack, fn _caster, @target_id, opts ->
      assert opts[:notify_on_survive] == {self(), StatusStrike, payload}
      {:error, :target_out_of_range}
    end)

    reject(&StatusInterpreter.apply_status/4)

    assert {:error, :target_out_of_range} =
             StatusStrike.cast(caster, @target_id, 5, definition, :sc_stun)
  end

  test "applies the status to a player target when the mob lookup misses" do
    caster = mob_caster()
    definition = definition(:shadow)
    payload = {@target_id, 2, definition, :sc_curse}

    expect(Combat, :execute_skill_attack, fn _caster, @target_id, opts ->
      assert opts[:notify_on_survive] == {self(), StatusStrike, payload}
      :ok
    end)

    stub(UnitRegistry, :unit_exists?, fn :mob, @target_id -> false end)

    expect(StatusInterpreter, :apply_status, fn :player, @target_id, :sc_curse, opts ->
      assert opts[:source_type] == :mob
      :ok
    end)

    assert {:ok, ^caster} = StatusStrike.cast(caster, @target_id, 2, definition, :sc_curse)
    assert :ok = StatusStrike.deferred(payload, caster)
  end

  test "derives caster_id and source_type from a player caster" do
    caster = %PlayerState{character_id: 777}
    definition = definition()
    payload = {@target_id, 3, definition, :sc_poison}

    expect(Combat, :execute_skill_attack, fn _caster, @target_id, opts ->
      assert opts[:notify_on_survive] == {self(), StatusStrike, payload}
      :ok
    end)

    stub(UnitRegistry, :unit_exists?, fn :mob, @target_id -> true end)

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_poison, opts ->
      assert opts[:caster_id] == 777
      assert opts[:source_id] == 777
      assert opts[:source_type] == :player
      :ok
    end)

    assert {:ok, ^caster} = StatusStrike.cast(caster, @target_id, 3, definition, :sc_poison)
    assert :ok = StatusStrike.deferred(payload, caster)
  end
end
