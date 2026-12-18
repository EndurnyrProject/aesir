defmodule Aesir.ZoneServer.Mmo.ItemManagement.BonusDestinationReadersTest do
  @moduledoc "Checks that each equipment bonus destination has a consumer in the engine."
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.Mmo.ItemManagement.RathenaScript.BonusKeys

  # Like the status modifier check, this inventory records actual readers, not
  # mentions of the keys by producers or consumers of a differently shaped key.
  @flat_readers ~w(
    str agi vit int dex luk pow sta wis spl con crt all_stats
    atk weapon_atk left_weapon_atk matk def def_rate def2_rate mdef mdef_rate hit flee
    critical crit_rate max_hp max_sp max_hp_rate max_sp_rate aspd aspd_rate atk_rate matk_rate
    hit_rate perfect_dodge patk smatk res mres hplus
    varcast_rate variable_cast delay_rate fixed_cast fixcast_rate sp_cost_rate no_gemstone
    no_cast_cancel no_cast_cancel2
    long_atk_rate short_atk_rate non_crit_atk_rate crit_atk_rate crit_def_rate critical_long
    arrow_critical perfect_hit perfect_hit_rate splash_range long_atk_def near_atk_def
    critical_def misc_atk_def no_size_fix no_knockback no_walk_delay
    unbreakable unbreakable_weapon unbreakable_armor unbreakable_helm unbreakable_shield
    unbreakable_garment unbreakable_shoes break_weapon_rate break_armor_rate class_change
    hp_regen sp_regen no_regen movement_speed movement_speed_add
    hp_drain_rate hp_drain_percent hp_drain_value sp_drain_rate sp_drain_percent sp_drain_value
    left_hp_drain_rate left_hp_drain_percent left_hp_drain_value
    left_sp_drain_rate left_sp_drain_percent left_sp_drain_value
    hp_gain_value sp_gain_value magic_hp_gain_value magic_sp_gain_value long_sp_gain_value
    intravision short_weapon_damage_return magic_damage_return reduce_damage_return
    no_magic_damage atk_ele def_ele get_zeny add_steal_rate
    heal_power heal_power2 item_heal_rate item_sp_heal_rate
  )a

  @family_readers ~w(
    addele addsize addrace addclass left_addele left_addsize left_addrace left_addclass
    arrow_addele arrow_addsize arrow_addrace arrow_addclass addrace2 left_addrace2
    subrace subele subsize subclass subrace2 sub_def_ele sub_skill res_eff
    magic_addrace magic_addele magic_addsize magic_addclass magic_addrace2 magic_atk_ele
    magic_subsize magic_sub_def_ele coma_class coma_race critical_add_race
    hp_drain_race sp_drain_race hp_drain_class sp_drain_class
    left_hp_drain_race left_sp_drain_race left_hp_drain_class left_sp_drain_class
    add_damage_class left_add_damage_class add_def_monster add_skill_blow
    ignore_def_class ignore_def_class_flag ignore_def_race ignore_def_race_flag
    left_ignore_def_class_flag left_ignore_def_race_flag
    ignore_mdef_class ignore_mdef_race ignore_mdef_race_flag
    skill_atk skill_heal skill_heal2 skill_cooldown skill_delay skill_use_sp skill_use_sp_rate
    skill_varcast_rate skill_variable_cast skill_fixed_cast skill_fixcast_rate
    exp_add_class exp_add_race drop_add_race add_monster_drop add_monster_drop_group sp_gain_race
    add_item_heal add_item_sp_heal add_item_group_heal add_item_group_sp_heal
    hp_regen_bonus hp_loss_bonus sp_regen_bonus sp_loss_bonus
    add_eff add_eff2 add_eff_when_hit add_eff_duration add_eff_when_hit_duration
    arrow_add_eff arrow_add_eff2
    hp_vanish_rate hp_vanish_percent sp_vanish_rate sp_vanish_percent
    hp_vanish_race_rate hp_vanish_race_percent sp_vanish_race_rate sp_vanish_race_percent
    def_set_race_rate def_set_race_duration def_set_race_value
    mdef_set_race_rate mdef_set_race_duration mdef_set_race_value
    no_recover_race_rate no_recover_race_duration
  )a

  # This list only shrinks as missing consumers are wired.
  @allowed [{:def_ratio_atk_class, :param}]

  test "each declared flat or parameterized destination has an engine reader" do
    source = BonusKeys.module_info(:compile)[:source]
    ast = source |> File.read!() |> Code.string_to_quoted!()

    {_, destinations} = Macro.prewalk(ast, [], &collect_destinations/2)

    missing =
      for key <- BonusKeys.destinations() ++ destinations,
          slot <- [nil, :weapon, :arrow, :shield],
          dest = BonusKeys.slot_destination(key, slot),
          not is_nil(dest),
          not read?(dest),
          dest not in @allowed,
          uniq: true,
          do: dest

    assert missing == [],
           "equipment bonus destinations without readers: #{inspect(Enum.sort(missing))}"
  end

  defp collect_destinations({:@, _, [{name, _, [{:%{}, _, entries}]}]} = node, acc),
    do: {node, Enum.flat_map(entries, &destinations(name, &1)) ++ acc}

  defp collect_destinations(node, acc), do: {node, acc}

  defp destinations(name, {_key, {:%{}, _, fields}})
       when name in [:param_keys, :flag_param_keys],
       do: [{Keyword.fetch!(fields, :family), :param}]

  defp destinations(:value_keys, {_key, {:%{}, _, fields}}),
    do: [Keyword.fetch!(fields, :dest)]

  defp destinations(name, {_key, {:%{}, _, fields}})
       when name in [:vanish_schemas, :race_vanish_schemas, :defender_proc_schemas],
       do: Enum.map(Keyword.values(fields), &{&1, :param})

  defp destinations(name, {_key, family})
       when name in [:interval_keys, :status_duration_families],
       do: [{family, :param}]

  defp destinations(_name, _entry), do: []

  defp read?(key) when is_atom(key), do: key in @flat_readers
  defp read?({family, _param}), do: family in @family_readers
end
