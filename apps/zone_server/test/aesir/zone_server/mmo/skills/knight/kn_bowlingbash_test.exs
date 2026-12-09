defmodule Aesir.ZoneServer.Mmo.Skills.Knight.KnBowlingbashTest do
  use ExUnit.Case, async: true
  import Mimic

  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.Knockback
  alias Aesir.ZoneServer.Mmo.Combat.SplashTargets
  alias Aesir.ZoneServer.Mmo.MobManagement.MobDefinition
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Knight.KnBowlingbash
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Equipment
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.BaseStats

  setup :set_mimic_from_context
  setup :verify_on_exit!

  @target_id 5_000
  @two_handed_sword 1_116
  # This mob is never registered in UnitRegistry, so any status row another
  # async test leaves behind under the same {:mob, id} key makes
  # `MobState.to_combatant/1` build a context for it and raise. Keep the
  # instance id out of the low range those tests reach for.
  @mob_caster_id 620_062

  describe "catalog registration" do
    test "definition carries the Renewal splash/target/sp values" do
      definition = definition()
      assert definition.max_level == 10
      assert definition.target_type == :target_enemy
      assert definition.damage_type == :damage
      assert definition.range == 2
      assert definition.sp_cost == [13, 14, 15, 16, 17, 18, 19, 20, 21, 22]
      assert KnBowlingbash.definition(:renewal).splash_radius == 2
      assert KnBowlingbash.definition(:renewal).hit_count == 2
      assert KnBowlingbash.definition(:renewal).fixed_cast_time == List.duplicate(350, 10)
      assert KnBowlingbash.definition(:renewal).after_cast_delay == List.duplicate(300, 10)
      assert KnBowlingbash.definition(:renewal).cooldown == List.duplicate(1000, 10)
      assert KnBowlingbash.definition(:pre_renewal).splash_radius == 1
      assert KnBowlingbash.definition(:pre_renewal).hit_count == 1
      assert KnBowlingbash.definition(:pre_renewal).cast_time == List.duplicate(700, 10)
      assert KnBowlingbash.definition(:pre_renewal).fixed_cast_time == []
    end
  end

  test "knockback definition follows each mode's source table" do
    assert KnBowlingbash.definition(:renewal).knockback == [1, 1, 2, 2, 3, 3, 4, 4, 5, 5]
    assert KnBowlingbash.definition(:pre_renewal).knockback == 1
  end

  describe "skill_ratio/1" do
    test "is 100 + 40 percent per level" do
      assert KnBowlingbash.skill_ratio(1) == 140
      assert KnBowlingbash.skill_ratio(5) == 300
      assert KnBowlingbash.skill_ratio(10) == 500
    end
  end

  describe "knockback_distance/1" do
    @tag game_mode: :renewal
    test "scales 1 cell per 2 levels, from 1 at level 1 to 5 at level 10" do
      assert KnBowlingbash.knockback_distance(1) == 1
      assert KnBowlingbash.knockback_distance(2) == 1
      assert KnBowlingbash.knockback_distance(3) == 2
      assert KnBowlingbash.knockback_distance(4) == 2
      assert KnBowlingbash.knockback_distance(5) == 3
      assert KnBowlingbash.knockback_distance(6) == 3
      assert KnBowlingbash.knockback_distance(7) == 4
      assert KnBowlingbash.knockback_distance(8) == 4
      assert KnBowlingbash.knockback_distance(9) == 5
      assert KnBowlingbash.knockback_distance(10) == 5
    end

    @tag game_mode: :pre_renewal
    test "classic keeps the database's one cell, which its hits never apply" do
      for level <- 1..10 do
        assert KnBowlingbash.knockback_distance(level) == 1
      end
    end
  end

  describe "hit_count/2" do
    @tag game_mode: :renewal
    test "is 2 with a one-handed weapon regardless of enemy count" do
      caster = build_player(fist())

      assert KnBowlingbash.hit_count(caster, 1) == 2
      assert KnBowlingbash.hit_count(caster, 2) == 2
      assert KnBowlingbash.hit_count(caster, 4) == 2
      assert KnBowlingbash.hit_count(caster, 10) == 2
    end

    @tag game_mode: :renewal
    test "is 2 with a two-handed sword and only the primary target in splash" do
      caster = build_player(two_handed_sword())

      assert KnBowlingbash.hit_count(caster, 1) == 2
    end

    @tag game_mode: :renewal
    test "is 3 with a two-handed sword and 2 or 3 enemies in splash" do
      caster = build_player(two_handed_sword())

      assert KnBowlingbash.hit_count(caster, 2) == 3
      assert KnBowlingbash.hit_count(caster, 3) == 3
    end

    @tag game_mode: :renewal
    test "is 4 with a two-handed sword and 4 or more enemies in splash" do
      caster = build_player(two_handed_sword())

      assert KnBowlingbash.hit_count(caster, 4) == 4
      assert KnBowlingbash.hit_count(caster, 7) == 4
    end

    @tag game_mode: :renewal
    test "is 2 for a mob caster regardless of enemy count" do
      caster = build_mob(@mob_caster_id, 10, 10)

      assert KnBowlingbash.hit_count(caster, 4) == 2
    end
  end

  describe "cast/4" do
    @tag game_mode: :renewal
    test "passes caster-centered mob-native and equipment blow with the base hit count" do
      caster = build_player(fist(), x: 10, y: 20)
      caster = put_in(caster.stats.modifiers.equipment, %{{:add_skill_blow, 62} => 3})
      level = 3

      stub(Combat, :resolve_combatant, fn @target_id ->
        {:ok, %{unit_type: :mob, unit_id: @target_id, position: {15, 25}}}
      end)

      stub(Combat, :splash_targets, fn "prontera", {15, 25}, 2, _combatant -> [{:mob, 1}] end)

      expect(Combat, :execute_splash_attack, fn ^caster, {15, 25}, 2, opts ->
        assert caster.stats.modifiers.equipment[{:add_skill_blow, 62}] == 3
        assert opts[:skill_id] == 62
        assert opts[:skill_level] == level
        assert opts[:skill_ratio] == 220
        assert opts[:hit_divisions] == 2
        assert opts[:skip_crit] == true
        assert opts[:base_distance] == 2
        assert opts[:origin] == {10, 20}
        refute Keyword.has_key?(opts, :native_target_types)
        [101, 102]
      end)

      reject(&Combat.knockback/5)

      assert {:ok, ^caster} = KnBowlingbash.cast(caster, {:unit, @target_id}, level, definition())
    end

    @tag game_mode: :renewal
    test "raises the hit count to 3 for a two-handed sword with 2+ enemies in splash" do
      caster = build_player(two_handed_sword(), x: 10, y: 20)
      level = 1

      stub(Combat, :resolve_combatant, fn @target_id ->
        {:ok, %{unit_type: :mob, unit_id: @target_id, position: {15, 25}}}
      end)

      stub(Combat, :splash_targets, fn "prontera", {15, 25}, 2, _combatant ->
        [{:mob, 1}, {:mob, 2}]
      end)

      expect(Combat, :execute_splash_attack, fn ^caster, {15, 25}, 2, opts ->
        assert opts[:hit_divisions] == 3
        assert opts[:base_distance] == 1
        []
      end)

      reject(&Combat.knockback/5)

      assert {:ok, ^caster} = KnBowlingbash.cast(caster, {:unit, @target_id}, level, definition())
    end

    @tag game_mode: :renewal
    test "raises the hit count to 4 for a two-handed sword with 4+ enemies in splash" do
      caster = build_player(two_handed_sword(), x: 10, y: 20)
      level = 1

      stub(Combat, :resolve_combatant, fn @target_id ->
        {:ok, %{unit_type: :mob, unit_id: @target_id, position: {15, 25}}}
      end)

      stub(Combat, :splash_targets, fn "prontera", {15, 25}, 2, _combatant ->
        [{:mob, 1}, {:mob, 2}, {:mob, 3}, {:mob, 4}]
      end)

      expect(Combat, :execute_splash_attack, fn ^caster, {15, 25}, 2, opts ->
        assert opts[:hit_divisions] == 4
        assert opts[:base_distance] == 1
        []
      end)

      reject(&Combat.knockback/5)

      assert {:ok, ^caster} = KnBowlingbash.cast(caster, {:unit, @target_id}, level, definition())
    end

    @tag game_mode: :renewal
    test "passes the level-scaled distance through the canonical request" do
      caster = build_player(fist(), x: 10, y: 20)
      level = 9

      stub(Combat, :resolve_combatant, fn @target_id ->
        {:ok, %{unit_type: :mob, unit_id: @target_id, position: {15, 25}}}
      end)

      stub(Combat, :splash_targets, fn "prontera", {15, 25}, 2, _combatant -> [{:mob, 1}] end)

      expect(Combat, :execute_splash_attack, fn ^caster, {15, 25}, 2, opts ->
        assert opts[:base_distance] == 5
        assert opts[:origin] == {10, 20}
        [101]
      end)

      reject(&Combat.knockback/5)

      assert {:ok, ^caster} = KnBowlingbash.cast(caster, {:unit, @target_id}, level, definition())
    end

    test "propagates a target resolution error and deals no damage" do
      caster = build_player(fist())

      reject(&Combat.execute_splash_attack/4)
      reject(&Combat.knockback/5)

      stub(Combat, :resolve_combatant, fn @target_id -> {:error, :target_not_found} end)

      assert {:error, :target_not_found} =
               KnBowlingbash.cast(caster, {:unit, @target_id}, 1, definition())
    end

    @tag game_mode: :renewal
    test "casts from a mob caster with the base hit count" do
      caster = build_mob(@mob_caster_id, 10, 20)
      level = 2

      stub(Combat, :resolve_combatant, fn @target_id ->
        {:ok, %{unit_type: :mob, unit_id: @target_id, position: {15, 25}}}
      end)

      stub(Combat, :splash_targets, fn "prontera", {15, 25}, 2, _combatant -> [{:mob, 1}] end)

      expect(Combat, :execute_splash_attack, fn ^caster, {15, 25}, 2, opts ->
        assert opts[:hit_divisions] == 2
        refute Keyword.has_key?(opts, :native_target_types)
        []
      end)

      reject(&Combat.knockback/5)

      assert {:ok, ^caster} = KnBowlingbash.cast(caster, {:unit, @target_id}, level, definition())
    end
  end

  describe "classic chain" do
    # Caster at (10, 20) facing east; every cell walkable unless a test walls it.
    setup do
      stub(MapCache, :get, fn "prontera" -> {:ok, MapData.new("prontera", 200, 200)} end)

      stub(Knockback, :knockback, fn type, id, from_x, from_y, 1, opts ->
        {x, y} = opts[:position]
        refute opts[:source_boss?]
        landing = {x + sign(x - from_x), y + sign(y - from_y)}
        send(self(), {:push, {type, id}, landing})
        {:ok, landing}
      end)

      stub(Combat, :execute_skill_attack, fn _caster, ref, opts ->
        send(self(), {:hit, ref, opts})
        :ok
      end)

      :ok
    end

    test "strikes a lone target twice, pushing it one cell along the caster's facing" do
      place(%{{:mob, 1} => {11, 20}})

      assert {:ok, _caster} = bowl(10, {:mob, 1}, fn _ -> flunk("no chained enemy") end)

      assert_received {:push, {:mob, 1}, {12, 20}}
      assert hits() == [{:mob, 1}, {:mob, 1}]
    end

    test "each hit is a plain physical strike with no knockback, re-checked off the primary" do
      place(%{{:mob, 1} => {11, 20}})

      bowl(3, {:mob, 1}, fn _ -> 0 end)

      assert_received {:hit, {:mob, 1}, opts}
      assert opts[:skill_ratio] == 220
      assert opts[:skill_level] == 3
      assert opts[:equipment_blow] == false
      assert opts[:base_distance] in [nil, 0]
      assert opts[:skip_range] == true
      assert opts[:delivery] == {:splash, {:mob, 1}}
    end

    test "a wall in front stops the roll: one hit and no push" do
      place(%{{:mob, 1} => {11, 20}})
      stub(MapData, :check_cell, fn _map, x, y, :chk_wall -> {x, y} == {12, 20} end)

      bowl(10, {:mob, 1}, fn _ -> 0 end)

      refute_received {:push, _, _}
      assert hits() == [{:mob, 1}]
    end

    test "the target knocks over an enemy it reaches, which rolls in a random direction" do
      place(%{{:mob, 1} => {11, 20}, {:mob, 2} => {13, 21}})

      # Direction 6 is east in the sprite convention.
      bowl(10, {:mob, 1}, fn 8 -> 6 end)

      assert_received {:push, {:mob, 1}, {12, 20}}
      assert_received {:push, {:mob, 2}, {14, 21}}
      assert hits() == [{:mob, 2}, {:mob, 2}, {:mob, 1}, {:mob, 1}]
    end

    test "an enemy across the 40-cell gutter line is never reached" do
      caster = %{build_player(fist(), x: 45, y: 20) | dir: 2}
      place(%{{:mob, 1} => {41, 20}, {:mob, 2} => {39, 21}})

      KnBowlingbash.cast_at(:pre_renewal, caster, primary({:mob, 1}), 10, definition(), fn _ ->
        flunk("no chained enemy")
      end)

      assert_received {:push, {:mob, 1}, {40, 20}}
      refute_received {:push, {:mob, 2}, _}
      assert hits() == [{:mob, 1}, {:mob, 1}]
    end

    test "reached enemies are bowled in the map's block order, not by coordinate" do
      place(%{{:mob, 1} => {11, 20}, {:mob, 2} => {13, 19}, {:player, 7} => {13, 21}})

      stub(SplashTargets, :select, fn "prontera", _center, 6, _caster, _hits_caster, _opts ->
        [{:player, 7}, {:mob, 2}, {:mob, 1}]
      end)

      bowl(3, {:mob, 1}, fn 8 -> 6 end)

      assert hits() == [{:player, 7}, {:player, 7}, {:mob, 2}, {:mob, 2}, {:mob, 1}, {:mob, 1}]
    end
  end

  defp bowl(level, target, rng) do
    caster = %{build_player(fist(), x: 10, y: 20) | dir: 6}
    KnBowlingbash.cast_at(:pre_renewal, caster, primary(target), level, definition(), rng)
  end

  defp primary({type, id}), do: %{unit_type: type, unit_id: id}

  defp place(positions) do
    stub(SpatialIndex, :get_unit_position, fn type, id ->
      {x, y} = Map.fetch!(positions, {type, id})
      {:ok, {x, y, "prontera"}}
    end)

    stub(SplashTargets, :select, fn "prontera", _center, 6, _caster, _hits_caster, _opts ->
      Map.keys(positions)
    end)
  end

  defp hits do
    receive do
      {:hit, ref, _opts} -> [ref | hits()]
    after
      0 -> []
    end
  end

  defp sign(n) when n > 0, do: 1
  defp sign(n) when n < 0, do: -1
  defp sign(_n), do: 0

  defp definition do
    {:ok, definition} = Catalog.by_name(:kn_bowlingbash)
    definition
  end

  defp fist, do: %Equipment{}
  defp two_handed_sword, do: %Equipment{right_hand: @two_handed_sword}

  defp build_player(equipment, opts \\ []) do
    x = Keyword.get(opts, :x, 10)
    y = Keyword.get(opts, :y, 20)

    stats = %Stats{
      base_stats: %BaseStats{str: 1, agi: 1, vit: 1, int: 1, dex: 1, luk: 1},
      combat_stats: %{atk: 1, def: 1, hit: 1, flee: 1, perfect_dodge: 1, matk: 1},
      derived_stats: %{max_hp: 100, max_sp: 50, aspd: 150},
      progression: %PlayerProgression{base_level: 70, job_level: 50, learned_skills: %{}},
      equipment: equipment
    }

    %PlayerState{
      character_id: 1_000,
      account_id: 1_000,
      x: x,
      y: y,
      map_name: "prontera",
      stats: stats
    }
  end

  defp build_mob(id, x, y) do
    mob_definition = %MobDefinition{
      id: 1_002,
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
      mob: 1_002,
      amount: 1,
      respawn_time: 5_000,
      spawn_area: %MobSpawn.SpawnArea{x: x, y: y, xs: 0, ys: 0}
    }

    %MobState{
      instance_id: id,
      mob_id: 1_002,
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
