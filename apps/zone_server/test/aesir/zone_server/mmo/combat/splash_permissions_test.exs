defmodule Aesir.ZoneServer.Mmo.Combat.SplashPermissionsTest do
  @moduledoc """
  Combat bans and attack immunity on splash and lane targets. A trap or Ice
  Wall is an enemy of any caster, but answers to its placer: the caster's bans
  apply against the placer, and so does the placer's immunity.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.EquipComa
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Combat.MagicAttack
  alias Aesir.ZoneServer.Mmo.Combat.MagicDamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.SkillAttack
  alias Aesir.ZoneServer.Mmo.Combat.SplashTargets
  alias Aesir.ZoneServer.Mmo.Skill.Unit, as: SkillUnit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.CombatActionHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @map "splash_permissions"
  @bash 5

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    true = :ets.insert(EtsTable.table_for(:map_cache), {@map, MapData.new(@map, 40, 40)})
    now = System.monotonic_time(:millisecond)
    test_pid = self()

    manager =
      start_supervised!(
        {Manager,
         name: nil,
         clock: fn -> now end,
         schedule_tick: fn _, _ -> :ok end,
         unit_available?: fn _, _, _ -> true end}
      )

    Process.put({Manager, :server}, manager)
    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)
    stub(EquipComa, :trigger?, fn _attacker, _target -> false end)

    stub(DamageCalculator, :calculate_damage, fn _attacker, defender, _opts ->
      send(test_pid, {:calculated, defender.unit_id})
      {:ok, %{damage: 10, is_critical: false}}
    end)

    stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, defender, _opts ->
      send(test_pid, {:calculated, defender.unit_id})
      {:ok, %{damage: 10}}
    end)

    :ok
  end

  test "a disable_pvm player's physical and magic splash skip monsters" do
    caster = player(10, 10)
    mob = mob(11, 10).instance_id

    for banned <- [false, true] do
      if banned, do: put_flags(caster, [:pvm])
      SkillAttack.execute_splash_attack(caster, {10, 10}, 2, skill_id: @bash, skill_level: 1)
      MagicAttack.execute_magic_splash(caster, {10, 10}, 2, skill_id: @bash, skill_level: 1)

      if banned do
        refute_received {:calculated, ^mob}
      else
        assert_received {:calculated, ^mob}
        assert_received {:calculated, ^mob}
      end
    end
  end

  test "a disable_pvp player's splash skips a trap another player placed, even outside PvP" do
    caster = PlayerState.to_combatant(player(10, 10))
    placer = placer(2301)
    {:ok, trap} = SkillUnit.place(placer, :ht_landmine, 1, {12, 10})
    [cell] = Storage.get_cells_by_group(trap.group_id)

    select = fn ->
      SplashTargets.select(@map, {12, 10}, 1, caster, false, target_skill_units: true)
    end

    assert select.() == [{:skill_unit, cell.cell_id}]
    put_flags(caster, [:pvp])
    assert select.() == []
  end

  test "physical and magic splash skip an immune player and their homunculus" do
    caster = mob(10, 10)
    plain = player(11, 10)
    immune = player(12, 10)
    homunculus = homunculus(immune, 11, 11)
    plain_id = plain.character_id
    immune_id = immune.character_id

    splash = fn ->
      SkillAttack.execute_splash_attack(caster, {10, 10}, 2, skill_id: @bash, skill_level: 1)
      MagicAttack.execute_magic_splash(caster, {10, 10}, 2, skill_id: @bash, skill_level: 1)
    end

    splash.()

    for id <- [plain_id, immune_id, homunculus, plain_id, immune_id, homunculus] do
      assert_received {:calculated, ^id}
    end

    put_flags(immune, [:immune])
    splash.()

    assert_received {:calculated, ^plain_id}
    assert_received {:calculated, ^plain_id}
    refute_received {:calculated, ^immune_id}
    refute_received {:calculated, ^homunculus}
  end

  test "an immune player's Ice Wall is skipped by physical splash and a monster's magic lane" do
    placer = placer(2302)
    {:ok, wall} = SkillUnit.place(placer, :wz_icewall, 1, {14, 10})
    cell = Enum.find(Storage.get_cells_by_group(wall.group_id), &({&1.x, &1.y} == {14, 10}))
    cell_id = cell.cell_id
    caster = mob(10, 10)
    aim = mob(19, 10).instance_id
    lane = [skill_id: @bash, skill_level: 1, length: 5, width: 1, hits_ice_wall: true]

    for immune <- [false, true] do
      if immune, do: put_flags(placer, [:immune])

      SkillAttack.execute_splash_attack(caster, {14, 10}, 0,
        skill_id: @bash,
        skill_level: 1,
        hits_ice_wall: true
      )

      MagicAttack.execute_magic_line_attack(caster, {:mob, aim}, lane)

      if immune do
        refute_received {:calculated, ^cell_id}
      else
        assert_received {:calculated, ^cell_id}
        assert_received {:calculated, ^cell_id}
      end
    end
  end

  test "a delayed hit scheduled before the target turns immune still lands" do
    :ok = MapFlags.set_runtime(@map, :pvp, true)

    caster =
      player(10, 10,
        combat_stats: %CombatStats{atk: 50, hit: 200},
        derived_stats: %{aspd: 170},
        progression: %{base_level: 20, job_level: 20}
      )

    target = player(11, 10)

    assert {:ok, %{hit?: true}} =
             SkillAttack.execute_skill_attack(caster, {:player, target.character_id},
               skill_id: @bash,
               skill_level: 1,
               skill_ratio: 130,
               skip_range: true,
               report_hit: true
             )

    refute_received {:"$gen_cast", {:unit, {:apply_damage, _, _, _}}}
    assert_receive {:combat, {:land_hits, at}}, 2_000
    put_flags(target, [:immune])

    CombatActionHandler.land_hits(build(:session_state, game_state: caster), at)
    assert_received {:"$gen_cast", {:unit, {:apply_damage, 10, _, _}}}
  end

  defp player(x, y, stats \\ []) do
    stats = Map.merge(%{combat_stats: %CombatStats{hit: 500}}, Map.new(stats))
    player = build(:player_state, map_name: @map, x: x, y: y, stats: stats)
    player = put_in(player.stats.current_state.hp, 100)
    :ok = UnitRegistry.register_player(player, self())
    :ok = SpatialIndex.add_player(player.character_id, x, y, @map)
    player
  end

  defp placer(id) do
    placer =
      PlayerState.new(%Character{
        id: id,
        account_id: id,
        name: "Placer #{id}",
        last_map: @map,
        last_x: 30,
        last_y: 30,
        class: 11,
        sex: "F",
        base_level: 20,
        job_level: 20,
        hp: 100,
        sp: 100
      })

    :ok = UnitRegistry.register_player(placer, self())
    placer
  end

  defp mob(x, y) do
    id = System.unique_integer([:positive])
    mob = build(:mob_state, instance_id: id, map_name: @map, x: x, y: y)
    :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, id, x, y, @map)
    mob
  end

  defp homunculus(owner, x, y) do
    gid = System.unique_integer([:positive])

    homunculus =
      build(:homunculus_state,
        world_gid: gid,
        owner_character_id: owner.character_id,
        map_name: @map,
        x: x,
        y: y,
        hp: 100,
        lifecycle: :active
      )

    :ok = UnitRegistry.register_unit(:homunculus, gid, HomunculusState, homunculus, self())
    :ok = SpatialIndex.add_unit(:homunculus, gid, x, y, @map)
    gid
  end

  defp put_flags(%{character_id: id}, flags),
    do: :ok = UnitRegistry.put_combat_flags(id, self(), MapSet.new(flags))

  defp put_flags(%{unit_id: id}, flags),
    do: :ok = UnitRegistry.put_combat_flags(id, self(), MapSet.new(flags))
end
