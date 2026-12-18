defmodule Aesir.ZoneServer.Mmo.Combat.BlastMinePushTest do
  @moduledoc """
  A swing that deals damage to a Blast Mine slides it 3 cells away from the
  attacker, whoever swings; a miss, a swing dealing nothing, another trap or
  siege ground leaves it in place.
  """

  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.TestWait
  import Aesir.ZoneServer.DelayedHitTestHelper
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.DamageDealt
  alias Aesir.Net.SkillUnitUpdate
  alias Aesir.TestMob
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.AutoAttack
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Skill.Passives
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @map "blast_mine_push"

  setup :set_mimic_from_context
  setup :setup_ets_tables
  setup :disable_delay

  setup do
    :ets.insert(EtsTable.table_for(:map_cache), {@map, MapData.new(@map, 40, 40)})

    manager =
      start_supervised!(
        {Manager,
         name: nil,
         schedule_tick: fn _pid, _interval -> :ok end,
         unit_available?: fn _unit_type, _unit_id, _map_name -> true end}
      )

    Process.put({Manager, :server}, manager)
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)
    %{manager: manager, placer: player({20, 20})}
  end

  test "a player's damaging swing pushes a Blast Mine 3 cells away", ctx do
    mine = place(ctx.placer, :ht_blastmine, {10, 10})
    attacker = player({9, 10})

    assert :ok = Combat.execute_attack(attacker.stats, attacker, {:skill_unit, mine.cell_id})
    assert {:ok, %{x: 13, y: 10}} = Manager.targetable_cell(ctx.manager, mine.cell_id)
  end

  test "an off-hand hit pushes a Blast Mine once when the primary deals nothing", ctx do
    mine = place(ctx.placer, :ht_blastmine, {10, 10})
    attacker = player({9, 10})

    stats = %{
      attacker.stats
      | right_hand: build(:weapon_hand),
        left_hand: build(:weapon_hand, slot: :left_hand)
    }

    stub(DamageCalculator, :calculate_damage, fn _, _ ->
      {:ok, %{damage: 0, is_critical: false}}
    end)

    stub(DamageCalculator, :calculate_damage, fn _, _, _ ->
      {:ok, %{damage: 0, is_critical: false}}
    end)

    stub(DamageCalculator, :calculate_secondary_hand_damage, fn _, _, _ ->
      {:ok, %{damage: 100, is_critical: false}}
    end)

    assert :ok = Combat.execute_attack(stats, attacker, {:skill_unit, mine.cell_id})
    assert {:ok, %{x: 13, y: 10}} = Manager.targetable_cell(ctx.manager, mine.cell_id)
  end

  test "Double Attack shows two divisions and delivers their combined damage to the wall", ctx do
    assert {:ok, group} = Unit.place(ctx.placer, :wz_icewall, 1, {10, 10})
    wall = Enum.find(Storage.get_cells_by_group(group.group_id), &({&1.x, &1.y} == {10, 10}))
    attacker = player({9, 10})
    stub(Passives, :attack_procs, fn _ -> %{multi_hit: 2, chance: 100} end)

    stub(DamageCalculator, :calculate_damage, fn _, _, _ ->
      {:ok, %{damage: 37, is_critical: false}}
    end)

    stub(Broadcast, :to_in_range, fn _, _, _, _, packet -> send(self(), packet) end)

    assert :ok = Combat.execute_attack(attacker.stats, attacker, {:skill_unit, wall.cell_id})
    assert_received %DamageDealt{damage: 74, damage2: 0, div: 2}
    assert Storage.get_cell(wall.cell_id).hp == wall.hp - 74
  end

  test "a player's delayed swing pushes the Blast Mine before its hit lands", ctx do
    stub(Config, :delay_battle_damage?, fn -> true end)
    mine = place(ctx.placer, :ht_blastmine, {10, 10})
    attacker = player({10, 9})

    {%{at: _landing_at}, _player} =
      AutoAttack.execute_attack(
        attacker.stats,
        attacker,
        {:skill_unit, mine.cell_id},
        {:launch, & &1}
      )

    assert {:ok, %{x: 10, y: 13, hp: hp}} = Manager.targetable_cell(ctx.manager, mine.cell_id)
    assert hp == mine.hp
  end

  test "a player's delayed swing lands one attack motion from swing start even when it pushes",
       ctx do
    stub(Config, :delay_battle_damage?, fn -> true end)
    mine = place(ctx.placer, :ht_blastmine, {10, 10})
    attacker = player({10, 9})
    motion = PlayerState.to_combatant(attacker).amotion

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet ->
      started = System.monotonic_time(:millisecond)
      send(self(), {:broadcast_started, started})
      assert_eventually(fn -> System.monotonic_time(:millisecond) > started end, 1_000, 1)
      :ok
    end)

    before_swing = System.monotonic_time(:millisecond)

    {%DelayedHit.Landing{at: at}, _player} =
      AutoAttack.execute_attack(
        attacker.stats,
        attacker,
        {:skill_unit, mine.cell_id},
        {:launch, & &1}
      )

    assert_receive {:broadcast_started, broadcast_started}
    assert at in (before_swing + motion)..(broadcast_started + motion)
  end

  test "a player's swing shows the Blast Mine's durability loss where the push left it", ctx do
    test_pid = self()

    stub(Broadcast, :to_in_range, fn _map, x, y, _range, packet ->
      send(test_pid, {:in_range, {x, y}, packet})
      :ok
    end)

    allow(Broadcast, test_pid, ctx.manager)
    mine = place(ctx.placer, :ht_blastmine, {10, 10})
    attacker = player({9, 10})
    cell_id = mine.cell_id

    assert :ok = Combat.execute_attack(attacker.stats, attacker, {:skill_unit, cell_id})
    assert_receive {:in_range, position, %SkillUnitUpdate{cell_id: ^cell_id, hp_delta: delta}}
    assert position == {13, 10}
    assert delta < 0
  end

  test "a delayed swing reaches as far as the cell the push left the Blast Mine on", ctx do
    stub(Config, :delay_battle_damage?, fn -> true end)
    mine = place(ctx.placer, :ht_blastmine, {10, 10})
    attacker = player({10, 9})

    {landing, _player} =
      AutoAttack.execute_attack(
        attacker.stats,
        attacker,
        {:skill_unit, mine.cell_id},
        {:launch, & &1}
      )

    assert {:ok, %{x: 10, y: 13}} = Manager.targetable_cell(ctx.manager, mine.cell_id)

    :ok = DelayedHit.track(landing)
    DelayedHit.land_due(landing.at, build(:session_state, game_state: %{attacker | y: 30}))

    assert {:ok, %{hp: hp}} = Manager.targetable_cell(ctx.manager, mine.cell_id)
    assert hp < mine.hp
  end

  test "a Homunculus's damaging swing pushes a Blast Mine 3 cells away", ctx do
    mine = place(ctx.placer, :ht_blastmine, {10, 10})
    owner = player({20, 25})

    homunculus =
      build(:homunculus_state,
        owner_character_id: owner.character_id,
        owner_session_pid: self(),
        lifecycle: :active,
        hp: 100,
        max_hp: 100,
        world_gid: System.unique_integer([:positive]),
        map_name: @map,
        x: 11,
        y: 11,
        combat_stats: %{
          HomunculusState.__struct__().combat_stats
          | atk: 100,
            atk_min: 100,
            atk_max: 100
        }
      )

    assert :ok = AutoAttack.execute_homunculus_attack(homunculus, {:skill_unit, mine.cell_id})
    assert {:ok, %{x: 7, y: 7}} = Manager.targetable_cell(ctx.manager, mine.cell_id)
  end

  test "a monster's damaging swing pushes a Blast Mine 3 cells away", ctx do
    mine = place(ctx.placer, :ht_blastmine, {10, 10})

    assert :ok = Combat.execute_mob_attack(monster({11, 10}), {:skill_unit, mine.cell_id})
    assert {:ok, %{x: 7, y: 10}} = Manager.targetable_cell(ctx.manager, mine.cell_id)
  end

  test "a miss or a 0-damage swing pushes nothing", ctx do
    mine = place(ctx.placer, :ht_blastmine, {10, 10})
    mob = monster({11, 10})

    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :miss end)
    assert :ok = Combat.execute_mob_attack(mob, {:skill_unit, mine.cell_id})

    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)

    stub(DamageCalculator, :calculate_damage, fn _attacker, _target ->
      {:ok, %{damage: 0, is_critical: false}}
    end)

    assert :ok = Combat.execute_mob_attack(mob, {:skill_unit, mine.cell_id})
    assert {:ok, %{x: 10, y: 10}} = Manager.targetable_cell(ctx.manager, mine.cell_id)
  end

  test "another trap is not pushed by a swing", ctx do
    mine = place(ctx.placer, :ht_landmine, {10, 10})

    assert :ok = Combat.execute_mob_attack(monster({11, 10}), {:skill_unit, mine.cell_id})
    assert {:ok, %{x: 10, y: 10}} = Manager.targetable_cell(ctx.manager, mine.cell_id)
  end

  test "a Blast Mine on GvG ground is not pushed", ctx do
    mine = place(ctx.placer, :ht_blastmine, {10, 10})
    :ok = MapFlags.set_runtime(@map, :gvg_castle, true)

    assert :ok = Combat.execute_mob_attack(monster({11, 10}), {:skill_unit, mine.cell_id})
    assert {:ok, %{x: 10, y: 10}} = Manager.targetable_cell(ctx.manager, mine.cell_id)
  end

  defp place(placer, skill_name, cell) do
    assert {:ok, group} = Unit.place(placer, skill_name, 1, cell)
    [mine] = Storage.get_cells_by_group(group.group_id)
    mine
  end

  defp player({x, y}) do
    player =
      build(:player_state,
        map_name: @map,
        x: x,
        y: y,
        pending_map_load: nil,
        stats: %{progression: %{base_level: 1, job_level: 1}}
      )

    player = %{player | stats: Calculator.calculate_stats(player.stats, player.character_id)}
    :ok = UnitRegistry.register_player(player, self())
    :ok = SpatialIndex.add_unit(:player, player.character_id, x, y, @map)
    player
  end

  defp monster({x, y}) do
    mob =
      build(:mob_state,
        instance_id: System.unique_integer([:positive]),
        mob_data: TestMob.definition(atk: 80, atk2: 80, level: 30),
        map_name: @map,
        x: x,
        y: y
      )
      |> TestMob.publish()

    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, mob.instance_id, x, y, @map)
    mob
  end
end
