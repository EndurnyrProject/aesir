defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcDefenderTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.TestMob
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Npc.NpcDefender
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.Handlers.StatsHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  test "a targeted cast protects the selected unit without speeding up a slow walker" do
    caster =
      build(:mob_state, instance_id: 1001, mob_data: TestMob.definition()) |> TestMob.publish()

    data = TestMob.definition(walk_speed: 250)
    target = build(:mob_state, instance_id: 1002, mob_data: data) |> TestMob.publish()

    for mob <- [caster, target],
        do: UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())

    {:ok, definition} = Catalog.by_id(205)

    assert {:ok, ^caster} = NpcDefender.cast(caster, {:unit, target.instance_id}, 1, definition)
    refute StatusStorage.has_status?(:mob, caster.instance_id, :sc_armor)
    assert entry = StatusStorage.get_status(:mob, target.instance_id, :sc_armor)
    assert entry.expires_at - entry.started_at == 15_000
    {:noreply, buffed} = StatsHandler.handle_status_changed(:sc_armor, :apply, target)
    assert buffed.calculated.speed == 250
  end

  test "level five Defender reduces only ranged weapon and miscellaneous hits and slows fast monsters" do
    data = TestMob.definition(walk_speed: 125)
    mob = build(:mob_state, instance_id: 1001, mob_data: data) |> TestMob.publish()
    id = mob.instance_id
    UnitRegistry.register_unit(:mob, id, MobState, mob, self())

    row = %{
      skill: "NPC_DEFENDER",
      skill_id: 205,
      level: 5,
      target: :self,
      condition: %{type: :always}
    }

    assert :ok = Executor.execute(mob, row)
    assert entry = StatusStorage.get_status(:mob, id, :sc_armor)
    assert entry.expires_at - entry.started_at == 15_000
    {:noreply, buffed} = StatsHandler.handle_status_changed(:sc_armor, :apply, mob)
    assert buffed.calculated.speed == 200

    for {type, short?, expected} <- [
          {:physical, false, 12},
          {:misc, false, 12},
          {:magic, false, 103},
          {:physical, true, 103},
          {:misc, true, 103}
        ] do
      assert Interpreter.absorb_damage(:mob, id, 103, %{dmg_type: type, is_short: short?}) ==
               expected
    end

    :ok = Interpreter.remove_status(:mob, id, :sc_armor)
    {:noreply, reverted} = StatsHandler.handle_status_changed(:sc_armor, :removed, buffed)
    assert reverted.calculated.speed == 125

    assert Interpreter.absorb_damage(:mob, id, 103, %{dmg_type: :physical, is_short: false}) ==
             103
  end
end
