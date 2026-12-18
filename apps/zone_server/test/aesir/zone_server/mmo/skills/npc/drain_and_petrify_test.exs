defmodule Aesir.ZoneServer.Mmo.Skills.Npc.DrainAndPetrifyTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Map.LineOfSight
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.MobSkill.Selector
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup {Aesir.TestEtsSetup, :setup_ets_tables}
  setup :set_mimic_from_context
  setup :verify_on_exit!

  setup do
    stub(LineOfSight, :clear?, fn _, _, _ -> true end)

    target =
      build(:player_state,
        character_id: 42,
        x: 107,
        y: 100,
        stats: %{
          combat_stats: %CombatStats{mdef: 20},
          base_stats: %{luk: 0},
          progression: %{base_level: 1}
        }
      )

    :ok = UnitRegistry.register_player(target, self())
    SpatialIndex.add_player(target.character_id, target.x, target.y, target.map_name)

    caster =
      build(:mob_state,
        instance_id: 5001,
        hp: 100,
        skill_state: :berserk,
        target_ref: {:player, target.character_id},
        mob_data: build(:mob_definition, hp: 500)
      )

    :ok = UnitRegistry.register_unit(:mob, caster.instance_id, caster.__struct__, caster, self())
    SpatialIndex.add_unit(:mob, caster.instance_id, caster.x, caster.y, caster.map_name)
    {:ok, caster: caster}
  end

  test "Blood Drain heals for the hit's damage even on a kill and uses the row level", %{
    caster: caster
  } do
    row = build(:mob_skill_row, skill: "NPC_BLOODDRAIN", skill_id: 199, level: 3)
    assert {:cast, ^row} = Selector.select(caster, [row])

    expect(Combat, :execute_skill_attack, fn ^caster, 42, opts ->
      assert opts[:skill_ratio] == 300
      assert opts[:element] == :shadow
      assert opts[:ignore_flee] and opts[:skip_crit] and opts[:skip_range] and opts[:report_hit]
      {:ok, %{damage: 175, target_survives?: false}}
    end)

    expect(Broadcast, :to_in_range, fn _, _, _, _, packet ->
      assert %SkillEffect{skill_id: 28, src_id: 0, target_id: 5001, level: 175} = packet
      :ok
    end)

    assert {:ok, %{hp: 275}} = Executor.execute(caster, row)
  end

  test "Blood Drain displays the full damage but respects max HP and Frenzy", %{caster: caster} do
    row = build(:mob_skill_row, skill: "NPC_BLOODDRAIN", skill_id: 199)
    stub(Combat, :execute_skill_attack, fn _, _, _ -> {:ok, %{damage: 600}} end)

    expect(Broadcast, :to_in_range, 2, fn _, _, _, _, %SkillEffect{skill_id: 28, level: 600} ->
      :ok
    end)

    assert {:ok, %{hp: 500}} = Executor.execute(caster, row)
    :ok = StatusStorage.apply_status(:mob, caster.instance_id, :sc_berserk, duration: 30_000)
    assert :ok = Executor.execute(caster, row)
  end

  test "Blood Drain shows no heal on zero damage or attack failure", %{caster: caster} do
    row = build(:mob_skill_row, skill: "NPC_BLOODDRAIN", skill_id: 199)
    reject(&Broadcast.to_in_range/5)
    expect(Combat, :execute_skill_attack, fn _, _, _ -> {:ok, %{damage: 0}} end)
    assert :ok = Executor.execute(caster, row)

    expect(Combat, :execute_skill_attack, fn _, _, _ -> {:error, :target_not_found} end)
    assert {:error, :target_not_found} = Executor.execute(caster, row)
  end

  test "Petrify Attack rolls once on survival, with the wait included in the total", %{
    caster: caster
  } do
    row = build(:mob_skill_row, skill: "NPC_PETRIFYATTACK", skill_id: 180, level: 3)
    assert {:cast, ^row} = Selector.select(caster, [row])
    assert {:ok, 7} = Executor.skill_cast_range(row)

    expect(Combat, :execute_skill_attack, fn _, 42, opts ->
      assert opts[:skill_ratio] == 100
      assert opts[:hit_rate_bonus_pct] == 20
      assert opts[:skip_range] and opts[:skip_crit]
      refute opts[:element]
      send(self(), opts[:notify_on_survive])
      :ok
    end)

    assert :ok = Executor.execute(caster, row)
    refute StatusStorage.has_status?(:player, 42, :sc_stonewait)

    # Level 3's 60% chance reduced by 20 MDEF, in a single roll.
    expect(Resistance, :roll_rate, fn 4800 -> true end)
    pid = self()
    assert_received {^pid, module, payload}
    assert :ok = module.deferred(payload, caster)

    wait = StatusStorage.get_status(:player, 42, :sc_stonewait)
    assert wait.expires_at - wait.started_at == 100
    assert wait.val3 == if(GameMode.mode() == :renewal, do: 16_500, else: 19_900)
    assert wait.val1 == 3
    assert wait.val2 == caster.instance_id
    assert wait.source_id == caster.instance_id
    assert wait.source_type == :mob
  end
end
