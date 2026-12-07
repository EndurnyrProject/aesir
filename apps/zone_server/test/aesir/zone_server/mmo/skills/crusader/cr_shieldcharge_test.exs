defmodule Aesir.ZoneServer.Mmo.Skills.Crusader.CrShieldchargeTest do
  use ExUnit.Case, async: true
  import Mimic

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Crusader.CrShieldcharge
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression
  alias Aesir.ZoneServer.Unit.Stats.BaseStats
  alias Aesir.ZoneServer.Unit.Stats.DerivedStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  @target_id 5000
  @guard 2101
  @sword 1101
  @right_hand 2
  @left_hand 32

  setup do
    stub(UnitRegistry, :unit_exists?, fn :mob, @target_id -> true end)
    :ok
  end

  defp definition do
    {:ok, definition} = Catalog.by_id(250)
    definition
  end

  defp build_caster(equipped_items) do
    stats = %Stats{
      base_stats: %BaseStats{str: 1, agi: 1, vit: 10, int: 10, dex: 1, luk: 1},
      derived_stats: %DerivedStats{max_hp: 1000, max_sp: 100},
      progression: %PlayerProgression{base_level: 50, job_level: 40, learned_skills: %{}},
      equipment: Stats.equipment_from_inventory(equipped_items)
    }

    %PlayerState{character_id: 1000, x: 10, y: 20, stats: stats}
  end

  defp caster_with_shield do
    build_caster([
      %InventoryItem{nameid: @sword, amount: 1, equip: @right_hand, identify: 1},
      %InventoryItem{nameid: @guard, amount: 1, equip: @left_hand, identify: 1}
    ])
  end

  defp caster_without_shield do
    build_caster([
      %InventoryItem{nameid: @sword, amount: 1, equip: @right_hand, identify: 1}
    ])
  end

  defp mob_caster do
    %MobState{
      instance_id: 1,
      mob_id: 1_002,
      mob_data: Aesir.TestMob.definition(element: {:neutral, 1}, race: :formless, modes: []),
      spawn_ref: nil,
      x: 10,
      y: 20,
      map_name: "prontera",
      hp: 100,
      sp: 10,
      spawned_at: 0
    }
    |> Aesir.TestMob.publish(max_hp: 100, max_sp: 10)
  end

  describe "begin_attempt/4" do
    test "ok with a shield equipped" do
      caster = caster_with_shield()

      assert CrShieldcharge.begin_attempt(caster, {:unit, @target_id}, 1, definition()) ==
               {:ok, caster}
    end

    test "refused without a shield equipped" do
      assert CrShieldcharge.begin_attempt(
               caster_without_shield(),
               {:unit, @target_id},
               1,
               definition()
             ) == {:error, :requires_shield}
    end

    test "mob casters skip the shield gate" do
      caster = mob_caster()

      assert CrShieldcharge.begin_attempt(caster, {:unit, @target_id}, 1, definition()) ==
               {:ok, caster}
    end
  end

  describe "cast/4 damage ratio" do
    test "level 1 uses ratio 120 on the shield base" do
      caster = caster_with_shield()

      expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
        assert opts[:skill_id] == definition().id
        assert opts[:skill_level] == 1
        assert opts[:skill_ratio] == 120
        assert opts[:damage_base] == :shield
        assert opts[:skip_crit] == true
        assert opts[:notify_on_survive] == {self(), CrShieldcharge, {{:mob, @target_id}, 1}}
        :ok
      end)

      assert {:ok, ^caster} = CrShieldcharge.cast(caster, {:unit, @target_id}, 1, definition())
    end

    test "level 3 uses ratio 160" do
      caster = caster_with_shield()

      expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
        assert opts[:skill_ratio] == 160
        assert opts[:notify_on_survive] == {self(), CrShieldcharge, {{:mob, @target_id}, 3}}
        :ok
      end)

      assert {:ok, ^caster} = CrShieldcharge.cast(caster, {:unit, @target_id}, 3, definition())
    end

    test "level 5 uses ratio 200" do
      caster = caster_with_shield()

      expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
        assert opts[:skill_ratio] == 200
        assert opts[:notify_on_survive] == {self(), CrShieldcharge, {{:mob, @target_id}, 5}}
        :ok
      end)

      assert {:ok, ^caster} = CrShieldcharge.cast(caster, {:unit, @target_id}, 5, definition())
    end

    test "propagates an attack error without rolling riders" do
      caster = caster_with_shield()

      stub(Combat, :execute_skill_attack, fn ^caster, @target_id, _opts ->
        {:error, :target_out_of_range}
      end)

      reject(&Combat.knockback/5)
      reject(&StatusInterpreter.apply_status/4)

      assert {:error, :target_out_of_range} =
               CrShieldcharge.cast(caster, {:unit, @target_id}, 1, definition())
    end
  end

  describe "cast/4 riders" do
    test "the cast does not knock back or stun before a hit lands" do
      caster = caster_with_shield()

      stub(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
        assert opts[:notify_on_survive] == {self(), CrShieldcharge, {{:mob, @target_id}, 5}}
        :ok
      end)

      reject(&Combat.knockback/5)
      reject(&StatusInterpreter.apply_status/4)

      assert {:ok, ^caster} = CrShieldcharge.cast(caster, {:unit, @target_id}, 5, definition())
    end

    test "passes native and equipment blow through one canonical attack request" do
      caster = caster_with_shield()
      caster = put_in(caster.stats.modifiers.equipment, %{{:add_skill_blow, 250} => 2})

      expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
        assert caster.stats.modifiers.equipment[{:add_skill_blow, 250}] == 2
        assert opts[:base_distance] == 7
        assert opts[:origin] == {10, 20}
        assert opts[:native_target_types] == [:player, :mob, :homunculus]
        assert opts[:notify_on_survive] == {self(), CrShieldcharge, {{:mob, @target_id}, 3}}
        :ok
      end)

      stub(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_stun, _params -> :ok end)
      reject(&Combat.knockback/5)

      assert {:ok, ^caster} = CrShieldcharge.cast(caster, {:unit, @target_id}, 3, definition())
      assert :ok = CrShieldcharge.deferred({{:mob, @target_id}, 3}, caster)
    end

    @tag game_mode: :renewal
    test "applies sc_stun for 4500ms with the source chance on a survival notice" do
      caster = caster_with_shield()

      stub(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
        send(self(), :combined_blow_requested)
        assert opts[:notify_on_survive] == {self(), CrShieldcharge, {{:mob, @target_id}, 3}}
        :ok
      end)

      reject(&Combat.knockback/5)

      expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_stun, params ->
        assert_received :combined_blow_requested
        assert params[:duration] == 4_500
        assert params[:val1] == 3
        assert params[:success_rate] == 30
        :ok
      end)

      assert {:ok, ^caster} = CrShieldcharge.cast(caster, {:unit, @target_id}, 3, definition())
      assert :ok = CrShieldcharge.deferred({{:mob, @target_id}, 3}, caster)
    end

    @tag game_mode: :pre_renewal
    test "classic stuns for 5 seconds" do
      {:ok, definition} = Catalog.by_id(250)
      assert definition.duration == List.duplicate(5_000, 5)
    end

    test "forwards the level-one stun chance on a survival notice" do
      caster = caster_with_shield()

      stub(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
        assert opts[:base_distance] == 5
        assert opts[:notify_on_survive] == {self(), CrShieldcharge, {{:mob, @target_id}, 1}}
        :ok
      end)

      reject(&Combat.knockback/5)

      expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_stun, params ->
        assert params[:val1] == 1
        assert params[:success_rate] == 20
        {:error, :resisted}
      end)

      assert {:ok, ^caster} = CrShieldcharge.cast(caster, {:unit, @target_id}, 1, definition())
      assert :ok = CrShieldcharge.deferred({{:mob, @target_id}, 1}, caster)
    end
  end

  describe "mob_cast fallback" do
    test "a mob caster deals damage through the shield-base fallback (plain batk)" do
      caster = mob_caster()

      expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
        assert opts[:damage_base] == :shield
        assert opts[:origin] == {10, 20}
        assert opts[:notify_on_survive] == {self(), CrShieldcharge, {{:mob, @target_id}, 1}}
        :ok
      end)

      assert {:ok, ^caster} = CrShieldcharge.cast(caster, {:unit, @target_id}, 1, definition())
    end
  end
end
