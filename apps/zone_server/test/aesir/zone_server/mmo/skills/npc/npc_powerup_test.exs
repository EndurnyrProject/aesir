defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcPowerupTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.TestMob
  alias Aesir.ZoneServer.Mmo.Combat.AtkPercent
  alias Aesir.ZoneServer.Mmo.Mechanics.MobFormulas.PreRenewal
  alias Aesir.ZoneServer.Mmo.Mechanics.MobFormulas.Renewal
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.Handlers.StatsHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  test "Power Up doubles HIT after ordinary rate bonuses and before Blind rounds its reduction" do
    mob = build(:mob_state, mob_data: TestMob.definition())

    entries = [
      StatusEntry.new(:sc_inchitrate, 20, 0, 0, 0, 0, 0),
      StatusEntry.new(:sc_powerup, 200, 100, 0, 0, 0, 0),
      StatusEntry.new(:sc_blind, 1, 0, 0, 0, 0, 0)
    ]

    for formulas <- [PreRenewal, Renewal] do
      base = %{formulas.base(mob) | hit: 103}
      state = %{mob | base: base, calculated: base}
      # 103 + 20 = 123, doubled to 246, then reduced by 61.
      assert formulas.recalculate(state, entries, ["Hit"]).hit == 185
    end
  end

  test "Power Up triples the monster's attack rate and doubles HIT for five seconds per level" do
    mob =
      build(:mob_state, instance_id: 1001, mob_data: TestMob.definition()) |> TestMob.publish()

    id = mob.instance_id
    UnitRegistry.register_unit(:mob, id, MobState, mob, self())

    row = %{
      skill: "NPC_POWERUP",
      skill_id: 349,
      level: 3,
      target: :self,
      condition: %{type: :always}
    }

    hit = MobState.to_combatant(mob).combat_stats.hit

    assert :ok = Executor.execute(mob, row)
    assert entry = StatusStorage.get_status(:mob, id, :sc_powerup)
    assert entry.expires_at - entry.started_at == 15_000
    {:noreply, buffed} = StatsHandler.handle_status_changed(:sc_powerup, :apply, mob)
    assert MobState.to_combatant(buffed).combat_stats.hit == hit * 2
    assert AtkPercent.percent(:mob, nil, ModifierCalculator.get_all_modifiers(:mob, id)) == 300

    :ok = Interpreter.remove_status(:mob, id, :sc_powerup)
    {:noreply, reverted} = StatsHandler.handle_status_changed(:sc_powerup, :removed, buffed)
    assert MobState.to_combatant(reverted).combat_stats.hit == hit
    assert AtkPercent.percent(:mob, nil, ModifierCalculator.get_all_modifiers(:mob, id)) == 100
  end
end
