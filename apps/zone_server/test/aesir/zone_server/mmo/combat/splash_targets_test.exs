defmodule Aesir.ZoneServer.Mmo.Combat.SplashTargetsTest do
  use ExUnit.Case, async: true
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]
  import Mimic
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.TestMob
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.GatType
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.MiscDamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.SkillAttack
  alias Aesir.ZoneServer.Mmo.Combat.SplashTargets
  alias Aesir.ZoneServer.Mmo.MobManagement.Mobs
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :disable_delay
  setup :verify_on_exit!

  @caster_id 1000
  @map_name "prontera"
  @center {150, 150}

  defp build_caster do
    build(:player_state,
      character_id: @caster_id,
      account_id: @caster_id,
      x: 150,
      y: 150,
      map_name: @map_name,
      stats: %{
        combat_stats: %CombatStats{atk: 1, def: 1, hit: 200, flee: 1, perfect_dodge: 1},
        derived_stats: %{max_hp: 100, max_sp: 50, aspd: 150},
        current_state: %{hp: 100, sp: 50},
        progression: %{base_level: 1, job_level: 1}
      }
    )
  end

  defp build_mob(unit_id, x, y) do
    build(:mob_state,
      instance_id: unit_id,
      mob_data: TestMob.definition(sp: 50, def: 5, mdef: 3),
      map_name: @map_name,
      x: x,
      y: y
    )
  end

  defp stub_ground_unit_footprint do
    caster = build_caster()
    mob = build_mob(2001, 151, 150)

    stub(SpatialIndex, :get_all_units_in_range, fn @map_name, 150, 150, 2 ->
      [{:mob, 2001}, {:player, @caster_id}]
    end)

    stub(UnitRegistry, :get_unit, fn
      :mob, 2001 -> {:ok, {MobState, mob, self()}}
      :player, @caster_id -> {:ok, {PlayerState, caster, self()}}
    end)

    stub(UnitRegistry, :get_player_pid, fn @caster_id -> {:ok, self()} end)

    stub(SpatialIndex, :get_unit_position, fn
      :mob, 2001 -> {:ok, {151, 150, @map_name}}
      :player, @caster_id -> {:ok, {150, 150, @map_name}}
    end)
  end

  test "field selections include their owner only when the saved category allows it" do
    stub_ground_unit_footprint()
    caster = PlayerState.to_combatant(build_caster())
    refs = [{:mob, 2001}, {:player, @caster_id}]

    for {skill_id, skill_name} <- [{119, :ht_sandman}, {229, :am_demonstration}] do
      group = %Group{
        group_id: 1,
        skill_id: skill_id,
        skill_name: skill_name,
        caster_type: :player,
        caster_id: @caster_id,
        map_name: @map_name,
        field_all_targets: true
      }

      assert SplashTargets.select_field(group, @center, 2, caster) == refs
      assert SplashTargets.eligible(refs, caster, field: group) == refs

      refute {:player, @caster_id} in SplashTargets.select_field(
               %{group | field_all_targets: false},
               @center,
               2,
               caster
             )

      refute {:player, @caster_id} in SplashTargets.eligible(refs, caster,
               field: %{group | field_all_targets: false}
             )
    end
  end

  test "field splash splits among enemies while delivering to the owner" do
    stub_ground_unit_footprint()
    test_pid = self()

    stub(MiscDamageCalculator, :calculate_misc_damage, fn _attacker, target, opts ->
      send(test_pid, {:base_damage, target.unit_type, opts[:base_damage]})
      {:ok, %{damage: opts[:base_damage]}}
    end)

    stub(MobSession, :apply_damage, fn _pid, damage, _source, _metadata ->
      send(test_pid, {:delivered, :mob, damage})
      :ok
    end)

    stub(PlayerSession, :apply_damage, fn _pid, damage, _source, _metadata ->
      send(test_pid, {:delivered, :player, damage})
      :ok
    end)

    for {skill_id, skill_name} <- [{122, :ht_blastmine}, {123, :ht_claymoretrap}] do
      group = %Group{
        group_id: 1,
        skill_id: skill_id,
        skill_name: skill_name,
        level: 1,
        caster_type: :player,
        caster_id: @caster_id,
        map_name: @map_name,
        field_all_targets: true
      }

      assert :ok =
               SkillAttack.execute_field_misc_splash(build_caster(), @center, 2, group,
                 skill_id: skill_id,
                 skill_level: 1,
                 base_damage: 100,
                 split: true
               )

      assert_received {:base_damage, :mob, 100}
      assert_received {:base_damage, :player, 100}
      assert_received {:delivered, :mob, 100}
      assert_received {:delivered, :player, 100}
    end
  end

  test "without hits_caster the caster is excluded from its own ground unit's targets" do
    stub_ground_unit_footprint()

    assert Enum.sort(SplashTargets.select(@map_name, @center, 2, @caster_id)) == [{:mob, 2001}]
  end

  test "with hits_caster: true the caster is included in its own ground unit's targets" do
    stub_ground_unit_footprint()

    assert Enum.sort(SplashTargets.select(@map_name, @center, 2, @caster_id, true)) ==
             [{:mob, 2001}, {:player, @caster_id}]
  end

  test "authorize: replaces the enemy relation, keeping the caster excluded" do
    stub_ground_unit_footprint()
    test_pid = self()

    authorize = fn caster, target ->
      send(test_pid, {:asked, caster.unit_id, target.unit_type})
      false
    end

    assert SplashTargets.select(@map_name, @center, 2, @caster_id, false, authorize: authorize) ==
             []

    assert_received {:asked, @caster_id, :mob}
    refute_received {:asked, @caster_id, :player}

    assert SplashTargets.select(@map_name, @center, 2, @caster_id, false,
             authorize: fn _caster, _target -> true end
           ) == [{:mob, 2001}]
  end

  describe "wall check" do
    setup :setup_ets_tables

    setup do
      map = MapData.new("splash_wall", 40, 40) |> MapData.set_cell(11, 10, GatType.wall())
      true = :ets.insert(EtsTable.table_for(:map_cache), {"splash_wall", map})
      {:ok, mob_data} = Mobs.by_id(1002)

      for {id, x} <- [{3001, 12}, {3002, 9}] do
        mob =
          build(:mob_state,
            instance_id: id,
            mob_data: mob_data,
            map_name: "splash_wall",
            x: x,
            y: 10
          )

        :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
        :ok = SpatialIndex.add_unit(:mob, id, x, 10, "splash_wall")
      end

      caster =
        build(:player_state,
          character_id: 4001,
          account_id: 4001,
          x: 10,
          y: 10,
          map_name: "splash_wall"
        )

      %{caster: PlayerState.to_combatant(caster)}
    end

    test "a target behind a wall from the centre is skipped only by a range search", %{
      caster: caster
    } do
      walled = &SplashTargets.select("splash_wall", {10, 10}, 2, caster, false, &1)

      assert walled.(shoot_range_los: true) == [{:mob, 3002}]
      assert Enum.sort(walled.([])) == [{:mob, 3001}, {:mob, 3002}]
    end

    test "an area search checks walls from the middle of its map-clipped square", %{
      caster: caster
    } do
      map =
        MapData.new("splash_edge", 40, 40)
        |> MapData.set_cell(1, 5, GatType.wall())
        |> MapData.set_cell(1, 6, GatType.wall())

      true = :ets.insert(EtsTable.table_for(:map_cache), {"splash_edge", map})
      {:ok, mob_data} = Mobs.by_id(1002)

      for {id, x, y} <- [{3003, 2, 5}, {3004, 1, 7}] do
        mob =
          build(:mob_state,
            instance_id: id,
            mob_data: mob_data,
            map_name: "splash_edge",
            x: x,
            y: y
          )

        :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
        :ok = SpatialIndex.add_unit(:mob, id, x, y, "splash_edge")
      end

      caster = %{caster | map_name: "splash_edge", position: {0, 5}}
      edge = &SplashTargets.select("splash_edge", {0, 5}, 2, caster, false, &1)

      assert Enum.sort(edge.([])) == [{:mob, 3003}, {:mob, 3004}]
      assert edge.(area_los: true) == [{:mob, 3003}]
    end
  end

  describe "count_enemies/4" do
    setup :setup_ets_tables

    defp place(type, id, module, state, {x, y}) do
      :ok = UnitRegistry.register_unit(type, id, module, state, self())
      :ok = SpatialIndex.add_unit(type, id, x, y, "splash_count")
    end

    test "counts every enemy character in the square, walled, hidden or dead" do
      map = MapData.new("splash_count", 40, 40) |> MapData.set_cell(11, 10, GatType.wall())
      true = :ets.insert(EtsTable.table_for(:map_cache), {"splash_count", map})
      :ok = MapFlags.set_runtime("splash_count", :pvp, true)
      {:ok, mob_data} = Mobs.by_id(1002)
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

      for {id, x} <- [{6001, 10}, {6002, 12}] do
        mob =
          build(:mob_state,
            instance_id: id,
            mob_data: mob_data,
            map_name: "splash_count",
            x: x,
            y: 10
          )

        place(:mob, id, MobState, mob, {x, 10})
      end

      [caster | _others] =
        for {id, {x, y}, attrs} <- [
              {5001, {10, 9}, []},
              {6003, {9, 9}, []},
              {6004, {11, 11}, [action_state: :dead]},
              {6005, {8, 8}, [invincible_timer: make_ref()]}
            ] do
          state =
            build(
              :player_state,
              [character_id: id, account_id: id, map_name: "splash_count", x: x, y: y] ++ attrs
            )

          place(:player, id, PlayerState, state, {x, y})
          state
        end

      :ok = StatusStorage.apply_status(:player, 6003, :sc_hiding, val1: 1)

      companion =
        build(:homunculus_state,
          world_gid: 6006,
          owner_character_id: 5001,
          map_name: "splash_count",
          hp: 100
        )

      place(:homunculus, 6006, HomunculusState, companion, {9, 11})

      trapper =
        PlayerState.new(%Character{
          id: 6007,
          account_id: 6007,
          name: "Trapper",
          last_map: "splash_count",
          last_x: 30,
          last_y: 30,
          class: 11,
          sex: "F",
          base_level: 20,
          job_level: 20,
          hp: 100,
          sp: 100,
          str: 20,
          dex: 20,
          vit: 10,
          agi: 10,
          int: 10,
          luk: 0
        })

      place(:player, 6007, PlayerState, trapper, {30, 30})
      {:ok, trap} = Unit.place(trapper, :ht_landmine, 1, {10, 11})
      [cell] = Storage.get_cells_by_group(trap.group_id)
      caster = PlayerState.to_combatant(caster)

      assert SplashTargets.select("splash_count", {10, 10}, 2, caster, false,
               target_skill_units: true
             )
             |> Enum.member?({:skill_unit, cell.cell_id})

      assert SplashTargets.count_enemies("splash_count", {10, 10}, 2, caster) == 4
    end
  end
end
