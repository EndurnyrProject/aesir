defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.StanceKicksTest do
  use ExUnit.Case, async: true
  use Mimic
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.SkillDamage
  alias Aesir.Net.SkillEffect
  alias Aesir.TestMob
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.GatType
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skills.Taekwon.TkCounter
  alias Aesir.ZoneServer.Mmo.Skills.Taekwon.TkDownkick
  alias Aesir.ZoneServer.Mmo.Skills.Taekwon.TkStormkick
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :set_mimic_from_context
  setup :disable_delay

  describe "weapon delivery" do
    setup do
      caster =
        build(:player_state,
          x: 10,
          y: 10,
          stats: %{
            combat_stats: %CombatStats{hit: 1},
            current_state: %{sp: 25},
            derived_stats: %{aspd: 170},
            progression: %{base_level: 20, job_level: 20}
          }
        )

      :ok = UnitRegistry.register_unit(:player, caster.character_id, PlayerState, caster, self())
      map = MapData.new(caster.map_name, 40, 40) |> MapData.set_cell(10, 11, GatType.wall())
      :ets.insert(EtsTable.table_for(:map_cache), {caster.map_name, map})

      for {id, x, y} <- [{9710, 12, 10}, {9711, 10, 12}, {9712, 13, 10}] do
        mob =
          build(:mob_state, instance_id: id, x: x, y: y, map_name: caster.map_name)
          |> TestMob.publish()

        :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
        :ok = SpatialIndex.add_unit(:mob, id, x, y, caster.map_name)
      end

      # An attack with base damage 100 turns the requested ratio into damage.
      stub(DamageCalculator, :calculate_damage, fn _source, _target, opts ->
        {:ok, %{damage: Keyword.fetch!(opts, :skill_ratio), is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn _, _, _, _, packet ->
        send(self(), {:cast_packet, packet})
        :ok
      end)

      %{caster: caster}
    end

    test "Tornado strikes visible enemies and a live trap once, not blocked or distant enemies",
         %{
           caster: caster
         } do
      :ok = MapFlags.set_runtime(caster.map_name, :pvp, true)
      now = System.monotonic_time(:millisecond)

      manager =
        start_supervised!(
          {Manager,
           name: nil,
           clock: fn -> now end,
           schedule_tick: fn _, _ -> :ok end,
           unit_available?: fn _, _, _ -> true end}
        )

      Process.put({Manager, :server}, manager)

      owner = build(:player_state, x: 30, y: 30, stats: caster.stats)
      :ok = UnitRegistry.register_unit(:player, owner.character_id, PlayerState, owner, self())
      :ok = SpatialIndex.add_player(owner.character_id, owner.x, owner.y, owner.map_name)
      {:ok, trap} = Unit.place(owner, :ht_landmine, 1, {12, 9})
      [cell] = Storage.get_cells_by_group(trap.group_id)

      stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)

      assert {:ok, ^caster} =
               TkStormkick.cast(caster, {:unit, {:mob, 9710}}, 3, TkStormkick.definition())

      assert_received {:cast_packet, %SkillEffect{skill_id: 413, target_id: 9710}}

      assert_received {:cast_packet,
                       %SkillDamage{skill_id: 413, target_id: 9710, damage: 219, div: 3}}

      assert {:ok, struck} = Manager.targetable_cell(manager, cell.cell_id)
      assert struck.hp == cell.hp - 219

      assert_received {:cast_packet, %SkillDamage{skill_id: 413, target_id: id}}
                      when id == cell.cell_id

      refute_received {:cast_packet, %SkillDamage{skill_id: 413}}
    end

    test "a self request uses the attack target and the next kick cannot spend the same window",
         %{caster: caster} do
      stub(CharacterPersistence, :update_stats, fn _, _, _ -> :ok end)
      :ok = StatusStorage.apply_status(:player, caster.character_id, :sc_readycounter)
      :rand.seed(:exsss, {1, 1, 1})

      caster = put_in(caster.stats.progression.learned_skills, %{419 => 1})
      caster = %{caster | combat_target_id: 9710}
      now = System.monotonic_time(:millisecond)
      caster = TaekwonCombo.open_from_swing(caster, :hit, now)
      state = build(:session_state, game_state: caster)
      before_sp = caster.stats.current_state.sp

      assert {:noreply, first} = SkillHandler.handle_use_skill(state, 419, 1, caster.character_id)
      assert first.game_state.stats.current_state.sp == before_sp - 14
      assert first.game_state.taekwon_combo == nil
      assert_received {:cast_packet, %SkillDamage{skill_id: 419, target_id: 9710}}

      assert {:noreply, second} =
               SkillHandler.handle_use_skill(first, 419, 1, caster.character_id)

      assert second.game_state.stats.current_state.sp == before_sp - 14
      refute_received {:cast_packet, %SkillDamage{skill_id: 419}}
    end

    test "the direct skill interpreter refuses a known kick without an armed stance", %{
      caster: caster
    } do
      caster = put_in(caster.stats.progression.learned_skills, %{419 => 1})

      assert {:error, :invalid_combo} = Interpreter.cast(caster, 419, 1, {:unit, {:mob, 9710}})
      refute_received {:cast_packet, %SkillDamage{skill_id: 419}}
    end

    test "Counter lands at its own ratio without rolling accuracy", %{caster: caster} do
      stub(HitCalculations, :calculate_hit_result, fn _, _ -> flunk("Counter rolled accuracy") end)

      assert {:ok, ^caster} =
               TkCounter.cast(caster, {:unit, {:mob, 9710}}, 3, TkCounter.definition())

      assert_received {:cast_packet,
                       %SkillDamage{skill_id: 419, target_id: 9710, damage: 279, div: 3}}

      refute_received {:cast_packet, %SkillDamage{skill_id: 419}}
    end
  end

  test "Heel Drop applies its stun to a surviving target at the rank of the hit" do
    caster = build(:mob_state, instance_id: 9701) |> TestMob.publish()
    target = build(:mob_state, instance_id: 9702) |> TestMob.publish()
    :ok = UnitRegistry.register_unit(:mob, target.instance_id, MobState, target, self())

    :ok = SpatialIndex.add_unit(:mob, target.instance_id, target.x, target.y, target.map_name)

    notice =
      {{:mob, target.instance_id}, self(), target.deferred_epoch, caster.deferred_epoch, 3, 3_000}

    assert :ok = TkDownkick.deferred(notice, caster)

    assert %{val1: 3, source_id: 9701} =
             StatusStorage.get_status(:mob, target.instance_id, :sc_stun)
  end

  test "Heel Drop ignores a survival notice after the target disappears" do
    caster = build(:mob_state)
    target = {:mob, caster.instance_id + 1}

    assert :ok = TkDownkick.deferred({target, self(), 0, caster.deferred_epoch, 3, 3_000}, caster)
    refute StatusStorage.get_status(:mob, elem(target, 1), :sc_stun)
  end

  test "Heel Drop ignores a survival notice from before a same-map warp" do
    caster = build(:mob_state, instance_id: 9703) |> TestMob.publish()
    target = build(:mob_state, instance_id: 9704, deferred_epoch: 1) |> TestMob.publish()
    :ok = UnitRegistry.register_unit(:mob, target.instance_id, MobState, target, self())
    :ok = SpatialIndex.add_unit(:mob, target.instance_id, target.x, target.y, target.map_name)

    assert :ok = TkDownkick.deferred({{:mob, target.instance_id}, self(), 0, 0, 3, 3_000}, caster)
    refute StatusStorage.get_status(:mob, target.instance_id, :sc_stun)
  end
end
