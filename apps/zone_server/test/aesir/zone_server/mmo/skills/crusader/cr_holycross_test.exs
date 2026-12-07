defmodule Aesir.ZoneServer.Mmo.Skills.Crusader.CrHolycrossTest do
  use ExUnit.Case, async: true
  import Mimic

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Crusader.CrHolycross
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression
  alias Aesir.ZoneServer.Unit.Stats.BaseStats
  alias Aesir.ZoneServer.Unit.Stats.DerivedStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  @target_id 5000
  @two_handed_spear 1410
  @sword 1101
  @right_hand 2
  @both_hand 3

  setup do
    stub(UnitRegistry, :unit_exists?, fn :mob, @target_id -> true end)
    :ok
  end

  defp definition do
    {:ok, definition} = Catalog.by_id(253)
    definition
  end

  defp build_caster(weapon_nameid, equip_slot \\ @right_hand) do
    stats = %Stats{
      base_stats: %BaseStats{str: 1, agi: 1, vit: 10, int: 10, dex: 1, luk: 1},
      derived_stats: %DerivedStats{max_hp: 1000, max_sp: 100},
      progression: %PlayerProgression{base_level: 50, job_level: 40, learned_skills: %{}},
      equipment:
        Stats.equipment_from_inventory([
          %InventoryItem{nameid: weapon_nameid, amount: 1, equip: equip_slot, identify: 1}
        ])
    }

    %PlayerState{character_id: 1000, stats: stats}
  end

  describe "cast/4 damage ratio and element" do
    test "level 1 without a two-handed spear uses ratio 135" do
      caster = build_caster(@sword)

      expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
        assert opts[:skill_id] == definition().id
        assert opts[:skill_level] == 1
        assert opts[:skill_ratio] == 135
        assert opts[:element] == :holy
        assert opts[:hit_divisions] == -2
        assert opts[:skip_crit] == true
        assert opts[:notify_on_survive] == {self(), CrHolycross, {{:mob, @target_id}, 1}}
        :ok
      end)

      assert {:ok, ^caster} = CrHolycross.cast(caster, {:unit, @target_id}, 1, definition())
    end

    test "level 5 without a two-handed spear uses ratio 275" do
      caster = build_caster(@sword)

      expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
        assert opts[:skill_ratio] == 275
        assert opts[:notify_on_survive] == {self(), CrHolycross, {{:mob, @target_id}, 5}}
        :ok
      end)

      assert {:ok, ^caster} = CrHolycross.cast(caster, {:unit, @target_id}, 5, definition())
    end

    test "level 10 without a two-handed spear uses ratio 450" do
      caster = build_caster(@sword)

      expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
        assert opts[:skill_ratio] == 450
        assert opts[:notify_on_survive] == {self(), CrHolycross, {{:mob, @target_id}, 10}}
        :ok
      end)

      assert {:ok, ^caster} = CrHolycross.cast(caster, {:unit, @target_id}, 10, definition())
    end

    @tag game_mode: :renewal
    test "level 1 with a two-handed spear raises the ratio to 170" do
      caster = build_caster(@two_handed_spear, @both_hand)

      expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
        assert opts[:skill_ratio] == 170
        assert opts[:notify_on_survive] == {self(), CrHolycross, {{:mob, @target_id}, 1}}
        :ok
      end)

      assert {:ok, ^caster} = CrHolycross.cast(caster, {:unit, @target_id}, 1, definition())
    end

    @tag game_mode: :renewal
    test "level 5 with a two-handed spear raises the ratio to 450" do
      caster = build_caster(@two_handed_spear, @both_hand)

      expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
        assert opts[:skill_ratio] == 450
        assert opts[:notify_on_survive] == {self(), CrHolycross, {{:mob, @target_id}, 5}}
        :ok
      end)

      assert {:ok, ^caster} = CrHolycross.cast(caster, {:unit, @target_id}, 5, definition())
    end

    @tag game_mode: :renewal
    test "level 10 with a two-handed spear raises the ratio to 800" do
      caster = build_caster(@two_handed_spear, @both_hand)

      expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
        assert opts[:skill_ratio] == 800
        assert opts[:notify_on_survive] == {self(), CrHolycross, {{:mob, @target_id}, 10}}
        :ok
      end)

      assert {:ok, ^caster} = CrHolycross.cast(caster, {:unit, @target_id}, 10, definition())
    end

    @tag game_mode: :pre_renewal
    test "classic keeps the base ratio with a two-handed spear and skips the melee range check" do
      caster = build_caster(@two_handed_spear, @both_hand)

      expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
        assert opts[:skill_ratio] == 450
        assert opts[:skip_range] == true
        assert opts[:notify_on_survive] == {self(), CrHolycross, {{:mob, @target_id}, 10}}
        :ok
      end)

      assert {:ok, ^caster} = CrHolycross.cast(caster, {:unit, @target_id}, 10, definition())
      assert definition().range == 2
      assert definition().duration == List.duplicate(30_000, 10)
    end

    test "a bare-fixture player state with no stats falls back to the base ratio" do
      caster = %PlayerState{character_id: 1000}

      expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
        assert opts[:skill_ratio] == 135
        assert opts[:notify_on_survive] == {self(), CrHolycross, {{:mob, @target_id}, 1}}
        :ok
      end)

      assert {:ok, ^caster} = CrHolycross.cast(caster, {:unit, @target_id}, 1, definition())
    end

    test "a mob caster bypasses the weapon check and uses the base ratio" do
      caster = %{instance_id: 1}

      expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
        assert opts[:skill_ratio] == 135
        assert opts[:notify_on_survive] == {self(), CrHolycross, {{:mob, @target_id}, 1}}
        :ok
      end)

      assert {:ok, ^caster} = CrHolycross.cast(caster, {:unit, @target_id}, 1, definition())
    end
  end

  describe "cast/4 blind rider" do
    test "the cast does not roll blind before a survival notice" do
      caster = build_caster(@sword)

      stub(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
        assert opts[:notify_on_survive] == {self(), CrHolycross, {{:mob, @target_id}, 5}}
        :ok
      end)

      reject(&StatusInterpreter.apply_status/4)

      assert {:ok, ^caster} = CrHolycross.cast(caster, {:unit, @target_id}, 5, definition())
    end

    @tag game_mode: :renewal
    test "applies sc_blind for 18000ms with the source chance on a survival notice" do
      caster = build_caster(@sword)

      stub(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
        assert opts[:notify_on_survive] == {self(), CrHolycross, {{:mob, @target_id}, 5}}
        :ok
      end)

      expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_blind, params ->
        assert params[:duration] == 18_000
        assert params[:val1] == 5
        assert params[:success_rate] == 15
        :ok
      end)

      assert {:ok, ^caster} = CrHolycross.cast(caster, {:unit, @target_id}, 5, definition())
      assert :ok = CrHolycross.deferred({{:mob, @target_id}, 5}, caster)
    end

    test "forwards the level-one blind chance on a survival notice" do
      caster = build_caster(@sword)

      stub(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
        assert opts[:notify_on_survive] == {self(), CrHolycross, {{:mob, @target_id}, 1}}
        :ok
      end)

      expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_blind, params ->
        assert params[:val1] == 1
        assert params[:success_rate] == 3
        {:error, :resisted}
      end)

      assert {:ok, ^caster} = CrHolycross.cast(caster, {:unit, @target_id}, 1, definition())
      assert :ok = CrHolycross.deferred({{:mob, @target_id}, 1}, caster)
    end

    test "propagates an attack error without rolling blind" do
      caster = build_caster(@sword)

      stub(Combat, :execute_skill_attack, fn ^caster, @target_id, _opts ->
        {:error, :target_out_of_range}
      end)

      reject(&StatusInterpreter.apply_status/4)

      assert {:error, :target_out_of_range} =
               CrHolycross.cast(caster, {:unit, @target_id}, 1, definition())
    end
  end
end
