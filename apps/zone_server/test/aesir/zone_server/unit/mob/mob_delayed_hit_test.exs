defmodule Aesir.ZoneServer.Unit.Mob.MobDelayedHitTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.TestMob
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Mmo.Combat.AutoAttack
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Combat.OnHitEffects
  alias Aesir.ZoneServer.Mmo.Combat.SkillAttack
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.Handlers.CombatHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @bash 5
  @target_id 9_501

  setup :setup_ets_tables
  setup :set_mimic_from_context

  setup do
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)

    stub(DamageCalculator, :calculate_damage, fn _, _, _ ->
      {:ok, %{damage: 20, is_critical: false}}
    end)

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    stub(Coordinator, :mob_died, fn _map, _instance_id, _attacker -> :ok end)
    target()
    :ok
  end

  test "a monster with amotion 1500 lands its skill hit at 1000 ms" do
    caster = monster(9_401, attack_motion: 1_500)
    cast_at = System.monotonic_time(:millisecond)

    assert {:ok, %{hit?: true}} = bash(caster)
    refute_received {:"$gen_cast", {:unit, {:apply_damage, _, _, _}}}
    assert_receive {:combat, {:land_hits, at}}, 2_000
    assert at - cast_at >= 1_000 and at - cast_at < 1_500

    {:noreply, _caster} = CombatHandler.handle_land_hits(at, caster)
    assert_received {:"$gen_cast", {:unit, {:apply_damage, 20, {:mob, 9_401}, _}}}
  end

  test "a dead spawned monster's pending hits still land" do
    caster = monster(9_402)
    assert {:ok, %{hit?: true}} = bash(caster)
    assert_receive {:combat, {:land_hits, at}}, 2_000

    {:noreply, dead} =
      CombatHandler.handle_apply_damage(caster.hp, @target_id, %{caster | no_exp: true})

    assert dead.is_dead
    assert DelayedHit.pending?({:mob, 9_402})

    {:noreply, _dead} = CombatHandler.handle_land_hits(at, dead)
    assert_received {:"$gen_cast", {:unit, {:apply_damage, 20, {:mob, 9_402}, _}}}
  end

  test "a summoned monster's pending hits drop when it dies" do
    caster = monster(9_403, summoned: true)
    assert {:ok, %{hit?: true}} = bash(caster)
    assert_receive {:combat, {:land_hits, at}}, 2_000

    {:noreply, dead} =
      CombatHandler.handle_apply_damage(caster.hp, @target_id, %{caster | no_exp: true})

    refute DelayedHit.pending?({:mob, 9_403})

    {:noreply, _dead} = CombatHandler.handle_land_hits(at, dead)
    refute_received {:"$gen_cast", {:unit, {:apply_damage, _, _, _}}}
  end

  test "a dead spawned monster terminates only after its last landing" do
    caster = monster(9_404)
    assert {:ok, %{hit?: true}} = bash(caster)
    assert_receive {:combat, {:land_hits, at}}, 2_000

    assert {:noreply, ^caster} = CombatHandler.handle_terminate(caster)
    {:noreply, _caster} = CombatHandler.handle_land_hits(at, caster)
    refute_receive :terminate, at + 500 - System.monotonic_time(:millisecond)
    assert_receive :terminate, 2_000
    assert {:stop, :normal, ^caster} = CombatHandler.handle_terminate(caster)
  end

  test "a monster's skill hit waits its own database motion under 100 ms" do
    caster = monster(9_405, attack_motion: 48)
    cast_at = System.monotonic_time(:millisecond)

    assert {:ok, %{hit?: true}} = bash(caster)
    assert_receive {:combat, {:land_hits, at}}, 2_000
    assert at - cast_at < 100

    instant = monster(9_406, attack_motion: 1)
    assert {:ok, %{hit?: true}} = bash(instant)
    assert_received {:"$gen_cast", {:unit, {:apply_damage, 20, {:mob, 9_406}, _}}}
  end

  test "a dead summon refuses a hit scheduled after its death, a dead spawned monster keeps it" do
    for {id, summoned?} <- [{9_407, true}, {9_408, false}] do
      caster = monster(id, summoned: summoned?)
      dead = MobState.set_dead(caster)
      landing = landing(caster)

      {:noreply, _dead} = CombatHandler.handle_schedule_hit(landing, dead)
      assert DelayedHit.pending?({:mob, id}) == not summoned?
    end
  end

  describe "normal attack" do
    setup do
      stub(DamageCalculator, :calculate_damage, fn _, _ ->
        {:ok, %{damage: 20, is_critical: false}}
      end)

      :ok
    end

    test "a monster's normal attack lands after its amotion, capped at 1000 ms" do
      test_pid = self()

      stub(OnHitEffects, :after_hit, fn _attacker, _target, _stages, _opts ->
        send(test_pid, :on_hit_effects)
        :ok
      end)

      for {id, motion, earliest, latest} <- [
            {9_411, 500, 500, 1_000},
            {9_412, 1_500, 1_000, 1_500}
          ] do
        caster = monster(id, attack_motion: motion)
        swung_at = System.monotonic_time(:millisecond)

        assert :ok = AutoAttack.execute_mob_attack(caster, {:player, @target_id})
        refute_received {:"$gen_cast", {:unit, {:apply_damage, _, _, _}}}
        refute_received :on_hit_effects
        assert_receive {:combat, {:land_hits, at}}, 2_000
        assert at - swung_at >= earliest and at - swung_at < latest

        {:noreply, _caster} = CombatHandler.handle_land_hits(at, caster)

        assert_received {:"$gen_cast",
                         {:unit, {:apply_damage, 20, {:mob, ^id}, %{basic_attack?: true}}}}

        assert_received :on_hit_effects
      end
    end

    test "a monster's normal attack on a target that warped away is discarded" do
      caster = monster(9_413)

      assert :ok = AutoAttack.execute_mob_attack(caster, {:player, @target_id})
      assert_receive {:combat, {:land_hits, at}}, 2_000

      :ok = SpatialIndex.update_position(@target_id, 50, 50, "geffen")
      {:noreply, _caster} = CombatHandler.handle_land_hits(at, caster)
      refute_received {:"$gen_cast", {:unit, {:apply_damage, _, _, _}}}
    end
  end

  defp landing(caster) do
    attacker = MobState.to_combatant(caster)

    {:ok, target} =
      Aesir.ZoneServer.Mmo.Combat.TargetResolver.resolve_combatant({:player, @target_id})

    impact = DelayedHit.capture(attacker, target.position, target, self())

    %DelayedHit.Landing{
      at: impact.started_at + 500,
      caster: {:mob, caster.instance_id},
      impact: impact,
      land: fn mob, _target -> mob end
    }
  end

  defp bash(caster) do
    SkillAttack.execute_skill_attack(caster, {:player, @target_id},
      skill_id: @bash,
      skill_level: 1,
      skill_ratio: 130,
      skip_range: true,
      report_hit: true
    )
  end

  defp monster(id, opts \\ []) do
    spawn_ref =
      build(:mob_spawn,
        mob: 1_002,
        summoned: Keyword.get(opts, :summoned, false),
        spawn_area: %Aesir.ZoneServer.Mmo.MobManagement.MobSpawn.SpawnArea{x: 100, y: 100}
      )

    mob =
      id
      |> MobState.new(
        TestMob.definition(attack_motion: Keyword.get(opts, :attack_motion, 500)),
        spawn_ref,
        "prontera",
        100,
        100
      )
      |> TestMob.publish()

    :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, id, mob.x, mob.y, mob.map_name)
    mob
  end

  defp target do
    player =
      build(:player_state,
        character_id: @target_id,
        x: 101,
        y: 100,
        stats: %{combat_stats: %CombatStats{}, derived_stats: %{aspd: 170}}
      )

    player = put_in(player.stats.current_state.hp, 1_000)
    :ok = UnitRegistry.register_unit(:player, @target_id, PlayerState, player, self())
    :ok = SpatialIndex.add_player(@target_id, player.x, player.y, player.map_name)
  end
end
