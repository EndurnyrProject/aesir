defmodule Aesir.ZoneServer.Mmo.Skills.Wizard.WzFrostnovaTest do
  use ExUnit.Case, async: true
  use Mimic

  setup do
    stub(Aesir.ZoneServer.Unit.Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet ->
      :ok
    end)

    :ok
  end

  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]
  setup :set_mimic_from_context
  setup :disable_delay
  import Mimic

  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.MagicDamageCalculator
  alias Aesir.ZoneServer.Mmo.MobManagement.MobDefinition
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Layout
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage, as: SkillUnitStorage
  alias Aesir.ZoneServer.Mmo.Skills.Wizard.WzFrostnova
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Equipment
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.BaseStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :verify_on_exit!

  describe "definition/0" do
    @tag game_mode: :renewal
    test "matches the Renewal Frost Nova table at levels 1 and 10" do
      definition = WzFrostnova.definition()

      assert definition.max_level == 10
      assert definition.target_type == :self
      assert definition.damage_type == :damage
      assert definition.damage_kind == :magic
      assert definition.element == :water
      assert definition.splash_radius == 3
      assert WzFrostnova.definition(:pre_renewal).splash_radius == 2

      assert WzFrostnova.definition(:pre_renewal).cast_time == [
               6000,
               6000,
               5500,
               5500,
               5000,
               5000,
               4500,
               4500,
               4000,
               4000
             ]

      assert WzFrostnova.definition(:pre_renewal).fixed_cast_time == []
      assert WzFrostnova.definition(:pre_renewal).after_cast_delay == List.duplicate(1000, 10)
      assert definition.hit_count == 1
      assert definition.cast_time == [640, 640, 576, 576, 512, 512, 448, 448, 384, 384]
      assert definition.fixed_cast_time == [160, 160, 144, 144, 128, 128, 112, 112, 96, 96]
      assert definition.after_cast_delay == List.duplicate(200, 10)

      assert definition.duration == [
               1_500,
               3_000,
               4_500,
               6_000,
               7_500,
               9_000,
               10_500,
               12_000,
               13_500,
               15_000
             ]

      assert definition.sp_cost == [45, 43, 41, 39, 37, 35, 33, 31, 29, 27]
    end

    @tag game_mode: :renewal

    test "radius 3 includes the inner cells and 7x7 edge but excludes radius 4" do
      cells = Layout.square({150, 150}, WzFrostnova.definition().splash_radius)

      assert length(cells) == 49
      assert {150, 151} in cells
      assert {147, 147} in cells
      assert {153, 153} in cells
      refute {146, 150} in cells
      refute {150, 154} in cells
    end
  end

  describe "skill_ratio/1" do
    @tag game_mode: :renewal
    test "renewal is 100 plus 10 per level" do
      assert WzFrostnova.skill_ratio(1) == 110
      assert WzFrostnova.skill_ratio(10) == 200
    end

    @tag game_mode: :pre_renewal
    test "classic is two thirds of the renewal value" do
      assert WzFrostnova.skill_ratio(1) == 73
      assert WzFrostnova.skill_ratio(10) == 133
    end
  end

  describe "cast/4" do
    @tag game_mode: :renewal
    test "level 1 immediately attacks the caster-centered radius at 110% Water MATK" do
      caster = %PlayerState{character_id: 1_000, x: 150, y: 150}
      definition = WzFrostnova.definition()

      expect(Combat, :execute_magic_splash, fn ^caster, {150, 150}, 3, opts ->
        assert opts[:skill_id] == 88
        assert opts[:skill_level] == 1
        assert opts[:skill_ratio] == 110
        assert opts[:element] == :water
        assert opts[:split] == false
        assert opts[:line_of_sight] == true
        []
      end)

      reject(&StatusInterpreter.apply_status/4)

      assert {:ok, ^caster} = WzFrostnova.cast(caster, :self, 1, definition)
    end

    @tag game_mode: :renewal

    test "level 10 independently attempts a 15-second Freeze on each connected mob and player" do
      caster = %PlayerState{character_id: 1_000, x: 150, y: 150}
      definition = WzFrostnova.definition()
      resistance_roll = fn rate -> rate >= 83 end

      expect(Combat, :execute_magic_splash, fn ^caster, {150, 150}, 3, opts ->
        assert opts[:skill_ratio] == 200
        connect(opts, [{:mob, 2_001}, {:player, 2_002}])
      end)

      expect(StatusInterpreter, :apply_status, 2, fn unit_type, target_id, :sc_freeze, params ->
        assert {unit_type, target_id} in [{:mob, 2_001}, {:player, 2_002}]
        assert params[:duration] == 15_000
        assert params[:success_rate] == 83
        assert params[:val1] == 10
        assert params[:resistance_roll].(83)
        :ok
      end)

      assert {:ok, ^caster} =
               WzFrostnova.cast(caster, :self, 10, definition, resistance_roll)
    end

    test "level 1 Freeze chance accepts the exact 38 boundary and lasts 1.5 seconds" do
      caster = %PlayerState{character_id: 1_000, x: 150, y: 150}
      definition = WzFrostnova.definition()
      resistance_roll = fn rate -> 38 <= rate end

      stub(Combat, :execute_magic_splash, fn _, _, _, opts -> connect(opts, [{:mob, 2_001}]) end)

      expect(StatusInterpreter, :apply_status, fn :mob, 2_001, :sc_freeze, params ->
        assert params[:duration] == 1_500
        assert params[:success_rate] == 38
        assert params[:resistance_roll].(params[:success_rate])
        :ok
      end)

      assert {:ok, ^caster} =
               WzFrostnova.cast(caster, :self, 1, definition, resistance_roll)
    end

    test "level 1 Freeze chance rejects the adjacent 39 boundary" do
      caster = %PlayerState{character_id: 1_000, x: 150, y: 150}
      definition = WzFrostnova.definition()
      resistance_roll = fn rate -> 39 <= rate end

      stub(Combat, :execute_magic_splash, fn _, _, _, opts -> connect(opts, [{:mob, 2_001}]) end)

      expect(StatusInterpreter, :apply_status, fn :mob, 2_001, :sc_freeze, params ->
        refute params[:resistance_roll].(params[:success_rate])
        {:error, :resisted}
      end)

      assert {:ok, ^caster} =
               WzFrostnova.cast(caster, :self, 1, definition, resistance_roll)
    end

    test "resisted and immune Freeze attempts do not fail the damaging cast" do
      caster = %PlayerState{character_id: 1_000, x: 150, y: 150}
      definition = WzFrostnova.definition()

      stub(Combat, :execute_magic_splash, fn _, _, _, opts ->
        connect(opts, [{:mob, 2_001}, {:player, 2_002}])
      end)

      expect(StatusInterpreter, :apply_status, 2, fn
        :mob, 2_001, :sc_freeze, _params -> {:error, :resisted}
        :player, 2_002, :sc_freeze, _params -> {:error, :immune}
      end)

      assert {:ok, ^caster} = WzFrostnova.cast(caster, :self, 10, definition)
    end

    test "a non-player source freezes with 35% plus 3% per level" do
      caster =
        struct(Aesir.ZoneServer.Unit.Mob.MobState,
          instance_id: 5_000,
          map_name: "prontera",
          x: 150,
          y: 150
        )

      stub(Combat, :execute_magic_splash, fn _, _, _, opts ->
        opts[:additional_effect].(%{unit_type: :mob, unit_id: 5_000}, {:player, 2_002})
        [{:player, 2_002}]
      end)

      expect(StatusInterpreter, :apply_status, fn :player, 2_002, :sc_freeze, params ->
        assert params[:success_rate] == 65
        assert params[:caster_id] == 5_000
        assert params[:source_type] == :mob
        :ok
      end)

      assert {:ok, ^caster} = WzFrostnova.cast(caster, :self, 10, WzFrostnova.definition())
    end

    test "a hit that did not connect freezes nothing" do
      caster = %PlayerState{character_id: 1_000, x: 150, y: 150}
      stub(Combat, :execute_magic_splash, fn _, _, _, _opts -> [{:mob, 2_001}] end)
      reject(&StatusInterpreter.apply_status/4)

      assert {:ok, ^caster} = WzFrostnova.cast(caster, :self, 10, WzFrostnova.definition())
    end

    test "skips a unit on the caster's cell and one on a Land Protector cell" do
      caster = %PlayerState{character_id: 1_000, x: 150, y: 150}

      stub(SpatialIndex, :get_unit_position, fn
        :mob, 2_001 -> {:ok, {150, 150, "prontera"}}
        :mob, 2_002 -> {:ok, {151, 150, "prontera"}}
        :mob, 2_003 -> {:ok, {152, 150, "prontera"}}
      end)

      stub(SkillUnitStorage, :land_protected?, fn "prontera", x, _y -> x == 151 end)

      expect(Combat, :execute_magic_splash, fn _, _, _, opts ->
        assert Enum.filter([{:mob, 2_001}, {:mob, 2_002}, {:mob, 2_003}], opts[:target_filter]) ==
                 [{:mob, 2_003}]

        []
      end)

      assert {:ok, ^caster} = WzFrostnova.cast(caster, :self, 1, WzFrostnova.definition())
    end
  end

  # Each target took damage and survived: Frost Nova's on-hit effect runs.
  defp connect(opts, targets) do
    Enum.each(targets, &opts[:additional_effect].(%{unit_type: :player, unit_id: 1_000}, &1))
    targets
  end

  describe "real splash integration" do
    @tag game_mode: :renewal
    test "hits living enemy mobs through the 7x7 boundary while excluding caster, allies, players, dead, outside and blocked units" do
      caster = %{build_player(1_000, 150, 150) | party_id: 10, guild_id: 20}
      inner_id = 2_001
      boundary_id = 2_002
      outside_id = 2_003
      dead_id = 2_004
      blocked_id = 2_005
      ally_id = 3_001
      enemy_id = 3_002
      test_pid = self()

      mobs = %{
        inner_id => build_mob(inner_id, 149, 150),
        boundary_id => build_mob(boundary_id, 150, 153),
        outside_id => build_mob(outside_id, 154, 150),
        dead_id => %{build_mob(dead_id, 150, 149) | hp: 0, is_dead: true},
        blocked_id => build_mob(blocked_id, 153, 150)
      }

      players = %{
        ally_id => %{build_player(ally_id, 150, 151) | party_id: 10},
        enemy_id => build_player(enemy_id, 148, 150)
      }

      pids =
        (Map.keys(mobs) ++ Map.keys(players))
        |> Map.new(fn id -> {id, start_supervised!({Agent, fn -> nil end}, id: make_ref())} end)

      ids_by_pid = Map.new(pids, fn {id, pid} -> {pid, id} end)

      stub(Cell, :blocks_projectiles?, fn "prontera", x, y -> {x, y} == {151, 150} end)

      stub(SpatialIndex, :get_all_units_in_range, fn "prontera", 150, 150, 3 ->
        [
          {:player, 1_000},
          {:mob, inner_id},
          {:mob, boundary_id},
          {:mob, outside_id},
          {:mob, dead_id},
          {:mob, blocked_id},
          {:player, ally_id},
          {:player, enemy_id}
        ]
      end)

      stub(UnitRegistry, :get_unit, fn
        :mob, id -> {:ok, {MobState, Map.fetch!(mobs, id), Map.fetch!(pids, id)}}
        :player, id -> {:ok, {PlayerState, Map.fetch!(players, id), Map.fetch!(pids, id)}}
      end)

      stub(SpatialIndex, :get_unit_position, fn :mob, id ->
        mob = Map.fetch!(mobs, id)
        {:ok, {mob.x, mob.y, mob.map_name}}
      end)

      stub(UnitRegistry, :get_player_pid, fn id -> {:ok, Map.fetch!(pids, id)} end)

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, defender, opts ->
        assert defender.unit_id in [inner_id, boundary_id]
        assert opts[:skill_ratio] == 110
        assert opts[:element] == :water
        {:ok, %{damage: 40, is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

      stub(MobSession, :apply_damage, fn pid, 40, 1_000, _metadata ->
        id = Map.fetch!(ids_by_pid, pid)
        send(test_pid, {:damage, {:mob, id}})
        :ok
      end)

      stub(PlayerSession, :apply_damage, fn pid, 40, 1_000, _metadata ->
        id = Map.fetch!(ids_by_pid, pid)
        send(test_pid, {:damage, {:player, id}})
        :ok
      end)

      resistance_roll = fn rate -> rate >= 38 end

      stub(StatusInterpreter, :apply_status, fn unit_type, id, :sc_freeze, params ->
        assert params[:duration] == 1_500
        assert params[:success_rate] == 38
        assert params[:resistance_roll].(38)
        send(test_pid, {:freeze, {unit_type, id}})
        :ok
      end)

      assert {:ok, ^caster} =
               WzFrostnova.cast(
                 caster,
                 :self,
                 1,
                 WzFrostnova.definition(),
                 resistance_roll
               )

      expected = [{:mob, inner_id}, {:mob, boundary_id}]

      Enum.each(expected, fn target ->
        assert_received {:damage, ^target}
        assert_received {:freeze, ^target}
      end)

      refute_received {:damage, _target}
      refute_received {:freeze, _target}
    end
  end

  defp build_player(id, x, y) do
    stats = %Stats{
      base_stats: %BaseStats{str: 1, agi: 1, vit: 1, int: 1, dex: 1, luk: 1},
      combat_stats: %{atk: 1, def: 1, hit: 1, flee: 1, perfect_dodge: 1, matk: 100},
      derived_stats: %{max_hp: 100, max_sp: 50, aspd: 150},
      progression: %PlayerProgression{base_level: 1, job_level: 1, learned_skills: %{}},
      equipment: %Equipment{}
    }

    %PlayerState{
      character_id: id,
      account_id: id,
      x: x,
      y: y,
      map_name: "prontera",
      stats: stats
    }
  end

  defp build_mob(id, x, y) do
    mob_definition = %MobDefinition{
      id: 1002,
      aegis_name: "TEST_MOB",
      name: "TestMob",
      level: 1,
      hp: 100,
      sp: 50,
      base_exp: 10,
      job_exp: 5,
      atk: 10,
      matk: 0,
      def: 5,
      mdef: 3,
      stats: %{str: 10, agi: 10, vit: 10, int: 5, dex: 10, luk: 5},
      attack_range: 1,
      skill_range: 10,
      chase_range: 12,
      element: {:neutral, 1},
      race: :formless,
      size: :medium,
      walk_speed: 200,
      attack_delay: 1_000,
      attack_motion: 500,
      client_attack_motion: 500,
      damage_motion: 400,
      ai_type: 0,
      class: Aesir.ZoneServer.Mmo.MobManagement.MobMode.class([]),
      modes: [],
      drops: []
    }

    spawn = %MobSpawn{
      mob: 1002,
      amount: 1,
      respawn_time: 5_000,
      spawn_area: %MobSpawn.SpawnArea{x: x, y: y, xs: 0, ys: 0}
    }

    %MobState{
      instance_id: id,
      mob_id: 1002,
      mob_data: mob_definition,
      spawn_ref: spawn,
      x: x,
      y: y,
      map_name: "prontera",
      hp: 100,
      sp: 50,
      spawned_at: System.system_time(:second),
      aggro_list: %{}
    }
    |> Aesir.TestMob.publish(max_hp: 100, max_sp: 50)
  end
end
