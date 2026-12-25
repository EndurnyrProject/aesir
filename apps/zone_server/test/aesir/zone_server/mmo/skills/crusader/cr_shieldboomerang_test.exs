defmodule Aesir.ZoneServer.Mmo.Skills.Crusader.CrShieldboomerangTest do
  use ExUnit.Case, async: true
  import Aesir.TestEtsSetup, only: [setup_ets_tables: 1]
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]
  import Aesir.ZoneServer.Factory, only: [build: 2]
  import Mimic

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.MobManagement.MobDefinition
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn.SpawnArea
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Crusader.CrShieldboomerang
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  @caster_id 1_000
  @target_id 2_000
  @map "prontera"
  @guard 2101
  @left_hand 32

  defp definition do
    {:ok, definition} = Catalog.by_name(:cr_shieldboomerang)
    definition
  end

  describe "cast/4" do
    defp caster, do: %{character_id: @caster_id}

    @tag game_mode: :renewal
    test "skill_ratio scales as 80 * level% on the shield damage base at every level" do
      caster = caster()

      for level <- [1, 3, 5] do
        expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
          assert opts[:skill_id] == 251
          assert opts[:skill_level] == level
          assert opts[:skill_ratio] == 80 * level
          assert opts[:damage_base] == :shield
          assert opts[:skip_crit] == true
          assert opts[:skip_range] == true
          :ok
        end)

        assert {:ok, ^caster} =
                 CrShieldboomerang.cast(caster, {:unit, @target_id}, level, definition())
      end
    end

    @tag game_mode: :pre_renewal
    test "classic throws at 100 plus 30 per level percent" do
      assert CrShieldboomerang.skill_ratio(1) == 130
      assert CrShieldboomerang.skill_ratio(5) == 250
    end

    test "cast/4 propagates an attack error" do
      caster = caster()

      stub(Combat, :execute_skill_attack, fn ^caster, @target_id, _opts ->
        {:error, :dead_target}
      end)

      assert {:error, :dead_target} =
               CrShieldboomerang.cast(caster, {:unit, @target_id}, 3, definition())
    end
  end

  describe "under the Crusader link" do
    setup :setup_ets_tables
    setup :disable_delay

    # STR 10 at level 0 gives 10 status ATK in renewal and 11 in classic; the
    # shield adds 4 * 5 for its refine and 30 for its weight. The target has 20
    # DEF, no VIT and a flee nothing can hit.
    setup do
      attacker =
        build(:player_combatant, unit_id: @caster_id, str: 10, dex: 0, luk: 0, base_level: 0)

      target =
        build(:mob_combatant, unit_id: @target_id, def: 20, vit: 0, element: {:neutral, 1})

      target = put_in(target.combat_stats.flee, 10_000)
      target_state = build(:mob_state, instance_id: @target_id)

      stub(PlayerState, :to_combatant, fn _caster -> attacker end)
      stub(MobState, :to_combatant, fn _target -> target end)
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

      shield = %InventoryItem{
        nameid: @guard,
        amount: 1,
        equip: @left_hand,
        identify: 1,
        refine: 5
      }

      caster = player(x: 100, y: 100, inventory: [shield])
      caster = %{caster | inventory: %{0 => shield}}

      :ok = UnitRegistry.register_unit(:mob, @target_id, MobState, target_state, self())
      :ok = UnitRegistry.register_unit(:player, @caster_id, PlayerState, caster, self())
      :ok = SpatialIndex.add_unit(:mob, @target_id, 105, 105, "test_map")

      %{caster: caster}
    end

    test "a throw hits without rolling flee, for double damage before DEF", %{caster: caster} do
      :ok = link(:crusader)
      reject(&HitCalculations.calculate_hit_result/2)

      assert {:ok, ^caster} =
               CrShieldboomerang.cast(caster, {:unit, {:mob, @target_id}}, 5, definition())

      # Renewal: 20 + 100 at 400% is 480, at 4020/4200 is 459. Classic: 61 at 80%
      # less 1 is 47, at 250% is 117, doubled.
      assert_received {:"$gen_cast", {:combat, {:apply_damage, damage, @caster_id, _info}}}
      assert damage == if(GameMode.mode() == :renewal, do: 459, else: 234)
    end

    test "another link neither spares the flee roll nor adds damage", %{caster: caster} do
      :ok = link(:assassin)
      expect(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)

      assert {:ok, ^caster} =
               CrShieldboomerang.cast(caster, {:unit, {:mob, @target_id}}, 5, definition())

      # Renewal: 240 at 4020/4200.
      assert_received {:"$gen_cast", {:combat, {:apply_damage, damage, @caster_id, _info}}}
      assert damage == if(GameMode.mode() == :renewal, do: 229, else: 117)
    end

    test "a monster with the linked player's ID throws as usual" do
      :ok = link(:crusader)

      expect(Combat, :execute_skill_attack, fn _caster, @target_id, opts ->
        assert opts[:ignore_flee] == false
        assert opts[:status_damage_rate] == 0
        :ok
      end)

      assert {:ok, _caster} =
               CrShieldboomerang.cast(
                 mob_caster(x: 0, y: 0),
                 {:unit, @target_id},
                 5,
                 definition()
               )
    end
  end

  describe "begin_attempt/4 (shield gate)" do
    test "a shield-wielding player passes" do
      caster = shield_caster(x: 0, y: 0)

      assert {:ok, _caster} =
               CrShieldboomerang.begin_attempt(caster, {:unit, @target_id}, 1, definition())
    end

    test "a shieldless player is rejected" do
      caster = unarmed_caster(x: 0, y: 0)

      assert {:error, :requires_shield} =
               CrShieldboomerang.begin_attempt(caster, {:unit, @target_id}, 1, definition())
    end

    test "a mob caster bypasses the shield gate entirely" do
      caster = mob_caster(x: 0, y: 0)

      assert {:ok, _caster} =
               CrShieldboomerang.begin_attempt(caster, {:unit, @target_id}, 1, definition())
    end
  end

  defp link(link) do
    StatusStorage.apply_status(:player, @caster_id, :sc_spirit,
      val1: 5,
      val2: SoulLink.skill_id(link)
    )
  end

  defp shield_caster(x: x, y: y) do
    player(
      x: x,
      y: y,
      inventory: [%InventoryItem{nameid: @guard, amount: 1, equip: @left_hand, identify: 1}]
    )
  end

  defp unarmed_caster(x: x, y: y) do
    player(x: x, y: y, inventory: [])
  end

  defp player(x: x, y: y, inventory: inventory) do
    base =
      PlayerState.new(%Character{
        id: @caster_id,
        account_id: @caster_id,
        name: "Crusader",
        last_map: @map,
        last_x: x,
        last_y: y,
        sex: "M",
        str: 40,
        agi: 1,
        vit: 1,
        int: 1,
        dex: 1,
        luk: 1,
        base_level: 70,
        job_level: 40,
        class: 7
      })

    stats = %{base.stats | equipment: Stats.equipment_from_inventory(inventory)}
    %{base | stats: stats}
  end

  defp mob_caster(x: x, y: y) do
    mob_data =
      struct(MobDefinition, %{
        id: 1_002,
        aegis_name: "TEST_MOB",
        name: "Test Mob",
        level: 25,
        hp: 1_000,
        stats: %{str: 40, agi: 30, vit: 50, int: 20, dex: 35, luk: 15},
        atk: 50,
        matk: 60,
        def: 25,
        mdef: 10,
        attack_range: 2,
        skill_range: 11,
        chase_range: 12,
        walk_speed: 200,
        attack_delay: 1_200,
        attack_motion: 500,
        client_attack_motion: 400,
        damage_motion: 300,
        element: {:neutral, 1},
        race: :formless,
        size: :medium
      })

    spawn_ref = %MobSpawn{
      mob: 1_002,
      amount: 1,
      respawn_time: 5_000,
      spawn_area: %SpawnArea{x: x, y: y}
    }

    MobState.new(@caster_id, mob_data, spawn_ref, @map, x, y)
  end
end
