defmodule Aesir.ZoneServer.Mmo.ItemManagement.RathenaScript.BonusKeysTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.ItemManagement.EquipLocation
  alias Aesir.ZoneServer.Mmo.ItemManagement.EquipScript
  alias Aesir.ZoneServer.Mmo.ItemManagement.RathenaScript.BonusKeys
  alias Aesir.ZoneServer.Mmo.ItemManagement.RathenaScript.Transpiler
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.EquipmentFold

  setup :set_mimic_from_context

  test "full recovery is one flag even when two worn items grant it" do
    assert {:ok, program} = Transpiler.transpile_equip("bonus bRestartFullRecover;")
    assert EquipScript.eval(program, %{}) == %{restart_full_recover: 1}
    assert EquipScript.eval(program ++ program, %{}) == %{restart_full_recover: 1}
    assert EquipScript.eval(program, %{lr_flag: :arrow}) == %{}

    item = build(:item_definition, type: :armor, on_equip: program)
    stub(ItemManagement, :get_item_by_id, fn id when id == item.id -> {:ok, item} end)

    worn =
      for {slot, index} <- [right_accessory: 1, left_accessory: 2] do
        %InventoryItem{id: index, nameid: item.id, equip: EquipLocation.location_bit(slot)}
      end

    stats = EquipmentFold.apply_equipment_modifiers(build(:player_stats), worn)
    assert Stats.get_equipment_modifier(stats, :restart_full_recover) == 1
  end

  test "a numeric argument cannot change the full recovery flag" do
    assert {:ok, program} = Transpiler.transpile_equip("bonus bRestartFullRecover,50;")
    assert EquipScript.eval(program, %{}) == %{restart_full_recover: 1}
  end

  describe "destination/1" do
    test "bBaseAtk is equipment ATK and bAtk the running slot's hand weapon ATK" do
      assert BonusKeys.destination("bBaseAtk") == {:ok, :atk}
      assert BonusKeys.destination("bAtk") == {:ok, :weapon_atk}

      assert BonusKeys.slot_destination(:weapon_atk, nil) == :weapon_atk
      assert BonusKeys.slot_destination(:weapon_atk, :weapon) == :left_weapon_atk
      assert BonusKeys.slot_destination(:weapon_atk, :shield) == nil
      assert BonusKeys.slot_destination(:weapon_atk, :arrow) == nil

      assert BonusKeys.slot_destination(:atk, :shield) == :atk
      assert BonusKeys.slot_destination(:atk, :arrow) == nil
    end

    test "per-skill SP rates accumulate under the source cap" do
      assert BonusKeys.capped_rate_destination?({:skill_use_sp_rate, 28})
      refute BonusKeys.capped_rate_destination?({:skill_use_sp, 28})
      refute BonusKeys.capped_rate_destination?(:sp_cost_rate)

      assert BonusKeys.accumulate_capped_rate(nil, 12_000) == 10_000
      assert BonusKeys.accumulate_capped_rate(nil, -12_000) == -10_000
      assert BonusKeys.accumulate_capped_rate(9_000, 9_000) == 10_000
      assert BonusKeys.accumulate_capped_rate(-9_000, -9_000) == -18_000
    end
  end

  describe "bIgnoreDefRace and bIgnoreDefClass" do
    test "set a per-hand flag apart from the shared rate" do
      assert BonusKeys.flag_param_schema("bIgnoreDefRace") ==
               {:ok, %{family: :ignore_def_race_flag, param: :race, amount: 1}}

      assert BonusKeys.slot_destination({:ignore_def_race_flag, :brute}, nil) ==
               {:ignore_def_race_flag, :brute}

      assert BonusKeys.slot_destination({:ignore_def_class_flag, :boss}, :weapon) ==
               {:left_ignore_def_class_flag, :boss}

      assert BonusKeys.slot_destination({:ignore_def_race_flag, :brute}, :shield) == nil
      assert BonusKeys.slot_destination({:ignore_def_race_flag, :brute}, :arrow) == nil
    end
  end

  test "MDEF ignore flags and rates are shared by both hands and shields, but not ammunition" do
    for key <- [
          {:ignore_mdef_race_flag, :brute},
          {:ignore_mdef_race, :all},
          {:ignore_mdef_class, :boss}
        ] do
      assert BonusKeys.slot_destination(key, :weapon) == key
      assert BonusKeys.slot_destination(key, :shield) == key
      assert BonusKeys.slot_destination(key, :arrow) == nil
    end
  end

  describe "bNonCritAtkRate" do
    test "resolves to its own destination, excluded for ammunition scripts" do
      assert BonusKeys.destination("bNonCritAtkRate") == {:ok, :non_crit_atk_rate}
      assert BonusKeys.slot_destination(:non_crit_atk_rate, :arrow) == nil
      assert BonusKeys.slot_destination(:short_atk_rate, :arrow) == nil
      assert BonusKeys.slot_destination(:crit_atk_rate, :arrow) == :crit_atk_rate
      assert BonusKeys.slot_destination(:non_crit_atk_rate, nil) == :non_crit_atk_rate
    end
  end

  describe "bMiscAtkDef" do
    test "resolves to its own destination, excluded for ammunition scripts" do
      assert BonusKeys.destination("bMiscAtkDef") == {:ok, :misc_atk_def}
      assert BonusKeys.slot_destination(:misc_atk_def, :arrow) == nil
    end
  end

  describe "bCriticalDef" do
    test "resolves to its own destination, excluded for ammunition scripts" do
      assert BonusKeys.destination("bCriticalDef") == {:ok, :critical_def}
      assert BonusKeys.slot_destination(:critical_def, :arrow) == nil
      assert BonusKeys.slot_destination(:critical_def, nil) == :critical_def
    end
  end

  describe "random option keys on ammunition" do
    test "only the magic defense-element resist accumulates from an ammunition script" do
      assert BonusKeys.slot_destination({:magic_sub_def_ele, :fire}, :arrow) ==
               {:magic_sub_def_ele, :fire}

      assert BonusKeys.slot_destination({:magic_subsize, :large}, :arrow) == nil
      assert BonusKeys.slot_destination(:crit_def_rate, :arrow) == nil
      assert BonusKeys.slot_destination(:hplus, :arrow) == nil
      assert BonusKeys.slot_destination(:reduce_damage_return, :arrow) == nil

      assert BonusKeys.slot_destination({:magic_subsize, :large}, :shield) ==
               {:magic_subsize, :large}
    end
  end

  describe "ammunition on-hit statuses" do
    test "bAddEff and bAddEff2 count for ranged attacks only; the rest are not armed" do
      assert BonusKeys.slot_destination({:add_eff, :sc_stun}, :arrow) ==
               {:arrow_add_eff, :sc_stun}

      assert BonusKeys.slot_destination({:add_eff2, :sc_curse}, :arrow) ==
               {:arrow_add_eff2, :sc_curse}

      assert BonusKeys.slot_destination({:add_eff_when_hit, :sc_stun}, :arrow) == nil
      assert BonusKeys.slot_destination({:add_eff_on_skill, 5, :sc_stun}, :arrow) == nil
      assert BonusKeys.slot_destination({:add_eff, :sc_stun}, :weapon) == {:add_eff, :sc_stun}
    end
  end

  describe "flag_kind/1" do
    test "is :error for bonus3 keys outside the allow-list" do
      for key <- ~w(bAddEffOnSkill bAutoSpell bAddMonsterDropItem bAddRace bStr) do
        assert :error = BonusKeys.flag_kind(key)
      end
    end
  end
end
