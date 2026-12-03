defmodule Aesir.ZoneServer.Mmo.StatusEffect.ModifierReadersTest do
  @moduledoc """
  Guards against dead modifier keys: a status effect whose `modifiers/2`
  returns a key nothing in `lib/` reads silently does nothing (Aspersio,
  Enchant Poison and Benedictio all shipped that way). Emitted keys are
  extracted statically from every effect module's `modifiers/2` body and
  checked against the curated inventory of keys the engine actually reads.

  When this test fails, either the new key needs a reader wired into the
  engine, or the effect should emit one of the existing read keys.
  """
  use ExUnit.Case, async: true

  @effects_dir Path.join(
                 __DIR__,
                 "../../../../../lib/aesir/zone_server/mmo/status_effect/effects"
               )

  # Every modifier key with at least one reader in lib/. Grouped by reader.
  @read_keys MapSet.new([
               # PlayerState.intravision?/1, through observer-specific concealment rendering
               :intravision,
               # Stats.get_effective_stat/2 (base + trait stats)
               :str,
               :agi,
               :vit,
               :int,
               :dex,
               :luk,
               :pow,
               :sta,
               :wis,
               :spl,
               :con,
               :crt,
               # Homunculus.Stats.recompute/2 percent cuts (Divest Shield, Armor, Helm)
               :def_cut_rate,
               :vit_cut_rate,
               :int_cut_rate,
               # Stats.get_status_modifier/2 call sites + MobState.to_combatant
               :hit,
               :hit_rate,
               :blind_accuracy_rate,
               :flee,
               :flee_rate,
               :atk,
               :def,
               :matk,
               :matk_rate,
               :base_matk_rate,
               :mdef,
               :mdef2_rate,
               :aspd,
               :aspd_rate,
               :aspd_fixed_max,
               :aspd_assncross,
               :aspd_rate_max,
               :aspd_rate_strongest,
               :hom_aspd_rate,
               :critical,
               :critical_rate,
               :crit_atk_rate,
               :perfect_dodge,
               :movement_speed,
               :haste_rate,
               :move_haste2,
               :walk_delay_rate,
               :speed_rate_bonus,
               :hiding,
               :walk_speed_override,
               :def_override,
               :mdef_override,
               :walk_speed_floor,
               :aspd_penalty_rate,
               :max_hp,
               :max_hp_rate,
               :max_sp_rate,
               :max_sp_item_rate,
               :max_hp_equip_rate,
               :max_sp_equip_rate,
               :batk_rate,
               # DamageCalculator / MagicDamageCalculator / DamageShared
               :atk_bonus,
               :atk_rate,
               :skill_ratio,
               :bonus_atk_rate,
               :attack_element,
               :enchant_arms_element,
               # DamageCalculator renewal status ATK element (SC_SEVENWIND)
               :status_atk_weapon_element,
               :damage_bonus,
               :damage_multiplier,
               # PhysicalAttack.Renewal weapon component (renewal SC_WATK_ELEMENT)
               :watk_element_rate,
               # PhysicalAttack.Renewal equipment component after cardfix, before EDP
               :post_card_equip_atk,
               :def_bonus,
               :def_rate,
               :def2_rate,
               :defense_multiplier,
               :element_override,
               :ignore_size_penalty,
               :magic_damage_reduction,
               :no_magic_damage,
               # Endure.endure?/5
               :no_walk_delay,
               :max_weapon_damage,
               :mdef_rate,
               :post_defense_atk,
               :post_defense_atk_excludes,
               :phys_damage_reduction,
               :vit_bonus,
               :watk,
               :batk,
               :mastery_atk,
               # DamageInputs.player_attack_parts/4 (classic weapon roll)
               :level4_watk,
               # HitCalculations.normal_attack_hit_taken_flat/2
               :normal_ranged_hit_taken_flat,
               :subele_water,
               :subele_earth,
               :subele_fire,
               :subele_wind,
               :subele_holy,
               :subrace_demon,
               # NaturalHeal.plan/1
               :hp_regen_tick_rate,
               :sp_regen_tick_rate,
               :skill_hp_regen_tick_rate,
               :no_regen,
               :no_natural_hp_regen,
               :no_natural_sp_regen,
               :natural_sp_interval_multiplier,
               # NaturalHeal / handlers / Skill.Interpreter / Script.Dsl
               :hp_regen,
               :sp_regen,
               :exp_rate,
               :job_exp_rate,
               :drop_rate,
               :received_heal_rate,
               :no_death_penalty,
               :sp_cost_rate,
               :varcast_rate,
               :ailment_resist_rate
             ])

  # Tuple-shaped keys read by the damage calculators.
  @read_tuple_tags [
    :element_ratio,
    :magic_addsize,
    :magic_addrace,
    :pseudo_element_atk,
    :addele,
    :magic_atk_ele,
    :addrace2,
    :subrace2,
    :magic_addrace2,
    :res_eff,
    :percent_hp_regen_bonus
  ]

  test "every key emitted by an effect's modifiers/2 has a reader" do
    dead =
      @effects_dir
      |> Path.join("*.ex")
      |> Path.wildcard()
      |> Enum.flat_map(fn file ->
        file
        |> emitted_keys()
        |> Enum.reject(&read?/1)
        |> Enum.map(&{Path.basename(file), &1})
      end)

    assert dead == [],
           "modifier keys with no reader in lib/ (wire a reader or emit a read key): " <>
             inspect(dead)
  end

  defp read?(key) when is_atom(key), do: MapSet.member?(@read_keys, key)
  defp read?({tag, _}) when is_atom(tag), do: tag in @read_tuple_tags
  defp read?(_), do: false

  defp emitted_keys(file) do
    file
    |> File.read!()
    |> Code.string_to_quoted!()
    |> modifier_bodies()
    |> Enum.flat_map(&map_keys/1)
    |> Enum.uniq()
  end

  defp modifier_bodies(ast) do
    {_, bodies} =
      Macro.prewalk(ast, [], fn
        {:def, _, [{:modifiers, _, _} | _] = clause} = node, acc ->
          {node, [clause_body(clause) | acc]}

        node, acc ->
          {node, acc}
      end)

    bodies
  end

  defp clause_body([_head, [do: body]]), do: body
  defp clause_body(_), do: nil

  defp map_keys(nil), do: []

  defp map_keys(body) do
    {_, keys} =
      Macro.prewalk(body, [], fn
        {:%{}, _, pairs} = node, acc when is_list(pairs) ->
          {node, Enum.map(pairs, &literal_key/1) ++ acc}

        node, acc ->
          {node, acc}
      end)

    keys |> Enum.reject(&is_nil/1)
  end

  defp literal_key({key, _value}) when is_atom(key), do: key

  defp literal_key({{:{}, _, [tag, elem]}, _value}) when is_atom(tag) and is_atom(elem),
    do: {tag, elem}

  defp literal_key({{tag, elem}, _value}) when is_atom(tag) and is_atom(elem), do: {tag, elem}

  defp literal_key(_), do: nil
end
