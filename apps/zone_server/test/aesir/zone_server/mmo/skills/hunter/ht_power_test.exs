defmodule Aesir.ZoneServer.Mmo.Skills.Hunter.HtPowerTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Net.SkillDamage
  alias Aesir.TestMob
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Option
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skills.Hunter.HtBlitzbeat
  alias Aesir.ZoneServer.Mmo.Skills.Hunter.HtPower
  alias Aesir.ZoneServer.Mmo.Skills.Monk.Combo
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @beast_strafing 499
  @double_strafe 46
  @phantasmic_arrow 1009
  @blitz_beat 129
  @bow 1701
  @arrow 1750
  @ammo_slot 0x008000

  setup :set_mimic_from_context
  setup :disable_delay
  setup :setup_ets_tables

  setup do
    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", MapData.new("prontera", 400, 400)})
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)

    # An attack with base damage 100 turns the requested ratio into damage.
    stub(DamageCalculator, :calculate_damage, fn _attacker, _target, opts ->
      {:ok, %{damage: Keyword.fetch!(opts, :skill_ratio), is_critical: false}}
    end)

    stub(Broadcast, :to_in_range, fn _, _, _, _, packet ->
      send(self(), {:cast_packet, packet})
      :ok
    end)

    :ok
  end

  for race <- [:brute, :insect, :player_doram] do
    test "strikes a #{race} twice for 450 percent each at 50 STR with gear and statuses" do
      target = target(unquote(race))
      caster = archer() |> Combo.open_beast_strafing(now())

      assert {:ok, struck} = Interpreter.cast(caster, @beast_strafing, 1, {:unit, target})

      assert_received {:cast_packet,
                       %SkillDamage{skill_id: 499, target_id: ^target, damage: 900, div: 2}}

      assert_paid(caster, struck)
      assert struck.combo.stage == :idle
    end
  end

  test "a target of another race takes no hit, and the cast is still paid" do
    target = target(:plant)
    caster = archer() |> Combo.open_beast_strafing(now())

    assert {:ok, spent} = Interpreter.cast(caster, @beast_strafing, 1, {:unit, target})

    refute_received {:cast_packet, %SkillDamage{}}
    assert_paid(caster, spent)
    assert spent.combo == caster.combo
  end

  test "is refused silently and unpaid without the window or once its 2000 ms passed" do
    target = {:unit, target(:brute)}

    assert {:error, :invalid_combo} = Interpreter.cast(archer(), @beast_strafing, 1, target)

    late = archer() |> Combo.open_beast_strafing(now() - 2_000)
    assert {:error, :invalid_combo} = Interpreter.cast(late, @beast_strafing, 1, target)

    in_time = archer() |> Combo.open_beast_strafing(now() - 1_000)
    assert {:ok, _struck} = Interpreter.cast(in_time, @beast_strafing, 1, target)
  end

  test "another skill attack closes the window" do
    target = {:unit, target(:brute)}
    caster = archer() |> Combo.open_beast_strafing(now())

    assert {:ok, shot} = Interpreter.cast(caster, @phantasmic_arrow, 1, target)
    assert shot.combo.stage == :idle
  end

  test "a falcon strike set off by an earlier arrow closes the window Double Strafe opened" do
    target_id = target(:brute)

    assert {:ok, %{combo: %{stage: :beast_strafing}} = shot} =
             Interpreter.cast(archer(), @double_strafe, 10, {:unit, target_id})

    hit = %{target_type: :mob, target_id: target_id, position: {15, 10}}
    :ok = HtBlitzbeat.after_normal_hit(shot, hit, rng: fn _sides -> 0 end)
    assert_receive {:skill, {:deferred, HtBlitzbeat, _strike}} = strike

    session = build(:session_state, game_state: shot)
    assert {:noreply, %{game_state: struck}} = PlayerSession.handle_info(strike, session)

    assert_received {:cast_packet, %SkillDamage{skill_id: @blitz_beat, target_id: ^target_id}}
    assert struck.combo.stage == :idle

    assert {:error, :invalid_combo} =
             Interpreter.cast(struck, @beast_strafing, 1, {:unit, target_id})
  end

  for outcome <- [:hit, :miss] do
    test "Double Strafe opens the window on a #{outcome}" do
      stub(HitCalculations, :calculate_hit_result, fn _, _ -> unquote(outcome) end)

      assert {:ok, shot} =
               Interpreter.cast(archer(), @double_strafe, 10, {:unit, target(:plant)})

      assert shot.combo.stage == :beast_strafing
    end
  end

  test "Double Strafe opens no window for a caster without Beast Strafing, and ends an open one" do
    archer = archer()
    unlinked = put_in(archer.stats.link_skills, %{})
    target = {:unit, target(:brute)}

    assert {:ok, %{combo: %{stage: :idle}}} =
             Interpreter.cast(unlinked, @double_strafe, 10, target)

    open = %{unlinked | combo: Combo.open(Combo.new(), :beast_strafing, now() + 2_000)}
    assert {:ok, %{combo: %{stage: :idle}}} = Interpreter.cast(open, @double_strafe, 10, target)
  end

  test "a monster needs no window and strikes with its own STR" do
    stub(Targeting, :validate_enemy, fn _, _ -> :ok end)
    stats = %{str: 50, agi: 1, vit: 1, int: 1, dex: 1, luk: 1}

    mob =
      build(:mob_state,
        instance_id: System.unique_integer([:positive]),
        mob_data: TestMob.definition(stats: stats),
        x: 10,
        y: 10
      )
      |> TestMob.publish()

    target = {:unit, {:mob, target(:insect)}}

    assert {:ok, ^mob} = HtPower.begin_attempt(mob, target, 1, HtPower.definition())
    assert {:ok, ^mob} = HtPower.cast(mob, target, 1, HtPower.definition())
    assert_received {:cast_packet, %SkillDamage{skill_id: 499, damage: 900, div: 2}}
  end

  defp assert_paid(before, spent) do
    assert spent.stats.current_state.sp == before.stats.current_state.sp - 12
    assert spent.inventory[1].amount == before.inventory[1].amount - 1
  end

  # 30 allocated STR, 10 from equipment and 10 from statuses.
  defp archer do
    build(:player_state,
      option: Option.id(:falcon),
      x: 10,
      y: 10,
      stats: %{
        base_stats: %{str: 30, agi: 1, vit: 1, int: 1, dex: 1, luk: 1},
        combat_stats: %CombatStats{hit: 1},
        derived_stats: %{aspd: 170},
        equipment: %{right_hand: @bow},
        modifiers: %{equipment: %{str: 10}, status_effects: %{str: 10}},
        progression: %{
          job_id: 11,
          job_level: 50,
          learned_skills: %{@double_strafe => 10, @phantasmic_arrow => 1, @blitz_beat => 5}
        },
        link_skills: %{@beast_strafing => 1}
      },
      inventory: %{1 => %InventoryItem{nameid: @arrow, amount: 5, equip: @ammo_slot}}
    )
  end

  defp target(race) do
    mob =
      build(:mob_state,
        instance_id: System.unique_integer([:positive]),
        mob_data: TestMob.definition(race: race, hp: 10_000),
        x: 15,
        y: 10
      )
      |> TestMob.publish()

    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, mob.instance_id, mob.x, mob.y, mob.map_name)
    mob.instance_id
  end

  defp now, do: System.monotonic_time(:millisecond)
end
