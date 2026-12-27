defmodule Aesir.ZoneServer.Mmo.Skills.Npc.FormLocksTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.TestMob
  alias Aesir.ZoneServer.Mmo.Combat.Endure
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.AIStateMachine
  alias Aesir.ZoneServer.Unit.Mob.Handlers.CombatHandler
  alias Aesir.ZoneServer.Unit.Mob.Handlers.StatsHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  setup do
    data = TestMob.definition(def: 31, mdef: 15, modes: [:can_move, :can_attack])
    mob = build(:mob_state, instance_id: 1001, mob_data: data) |> TestMob.publish()
    UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    {:ok, mob: mob}
  end

  test "Keeping sets only hard DEF and holds the monster until early removal", %{mob: mob} do
    held = cast(mob, 201, "NPC_KEEPING", :sc_keeping, 30_000)
    assert held.calculated.def == 90
    assert held.calculated.def2 == mob.calculated.def2
    assert held.calculated.mdef == 15
    released = release(held, :sc_keeping)
    assert released.calculated.def == 31
  end

  test "Barrier returns one per division before consuming other effects, but never changes ticks or misses",
       %{mob: mob} do
    id = mob.instance_id
    held = cast(mob, 204, "NPC_BARRIER", :sc_barrier, 15_000)
    assert held.calculated.def == mob.calculated.def
    assert :ok = Interpreter.apply_status(:mob, id, :sc_aeterna, val1: 1, duration: 30_000)

    hit = %{dmg_type: :magic, div: 4}
    assert Interpreter.absorb_hit(:mob, id, 100, hit) == {4, :hit}
    assert Interpreter.absorb_hit(:mob, id, 100, %{dmg_type: :physical}) == {1, :hit}
    assert Interpreter.absorb_hit(:mob, id, 0, hit) == {0, :hit}
    assert Interpreter.absorb_hit(:mob, id, 17, %{status_tick?: true}) == {17, :hit}
    assert StatusStorage.has_status?(:mob, id, :sc_aeterna)

    release(held, :sc_barrier)
    assert Interpreter.absorb_hit(:mob, id, 100, hit) == {200, :hit}
  end

  test "a form change releases both stances before publishing the replacement", %{mob: mob} do
    held = cast(mob, 201, "NPC_KEEPING", :sc_keeping, 30_000)
    held = cast(held, 204, "NPC_BARRIER", :sc_barrier, 15_000)

    {:noreply, changed} = CombatHandler.handle_polymorph(1001, held)

    assert changed.mob_id == 1001
    refute StatusStorage.has_status?(:mob, mob.instance_id, :sc_keeping)
    refute StatusStorage.has_status?(:mob, mob.instance_id, :sc_barrier)
    assert_released(changed)
    refute_received {:"$gen_cast", {:casting, {:status_changed, :sc_keeping, :removed}}}
    refute_received {:"$gen_cast", {:casting, {:status_changed, :sc_barrier, :removed}}}
  end

  defp cast(mob, skill_id, name, status_id, duration) do
    row = %{skill: name, skill_id: skill_id, level: 1, target: :self, condition: %{type: :always}}
    assert :ok = Executor.execute(mob, row)
    assert entry = StatusStorage.get_status(:mob, mob.instance_id, status_id)
    assert entry.expires_at - entry.started_at == duration
    {:noreply, held} = StatsHandler.handle_status_changed(status_id, :apply, mob)
    refute AIStateMachine.attack_delay_over?(held, System.system_time(:millisecond))
    assert held.act_delay_until == held.attack_delay_until
    assert MobState.walk_delayed?(held, entry.expires_at - 1)
    refute MobState.walk_delayed?(held, entry.expires_at)
    assert Endure.shown?(:mob, mob.instance_id)
    held
  end

  defp release(held, status_id) do
    :ok = Interpreter.remove_status(:mob, held.instance_id, status_id)
    assert_received {:"$gen_cast", {:casting, {:status_changed, ^status_id, :removed}}}
    {:noreply, released} = StatsHandler.handle_status_changed(status_id, :removed, held)
    assert_released(released)
    released
  end

  defp assert_released(released) do
    assert AIStateMachine.attack_delay_over?(released, System.system_time(:millisecond))
    assert released.act_delay_until <= System.system_time(:millisecond)
    refute MobState.walk_delayed?(released, Endure.now())
    refute Endure.shown?(:mob, released.instance_id)
  end
end
