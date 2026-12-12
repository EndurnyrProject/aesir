defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjKunai do
  @moduledoc """
  Throw Kunai throws one Kunai, consumed hit or miss, for three hits.

  Renewal strikes for `100 * level` percent and never misses. Pre-renewal
  strikes for 100 percent and can miss: after the attribute step a player adds
  three times the Kunai's ATK, then the whole damage is taken as neutral again
  for any caster, so a missed throw still deals that flat ATK. The three hits
  multiply the one calculated hit.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 524,
    name: :nj_kunai,
    shows_own_effect: true,
    hit: :multi_hit,
    display_name: "Throw Kunai",
    max_level: 5,
    requires: [],
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: :weapon,
    range: 9,
    element: :weapon,
    hit_count: 3,
    require_ammo: [:kunai],
    ammo_qty: List.duplicate(1, 5),
    sp_cost: [renewal: List.duplicate(10, 5), pre_renewal: [30, 25, 20, 15, 10]],
    cooldown: [renewal: List.duplicate(200, 5), pre_renewal: []],
    after_cast_delay: [renewal: [], pre_renewal: List.duplicate(1000, 5)],
    ignore_flee: [renewal: true, pre_renewal: false],
    ignore_atk_card: [renewal: false, pre_renewal: true]

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @impl Active
  def cast(caster, {:unit, target}, level, definition) do
    with :ok <- strike(caster, target, level, definition), do: {:ok, caster}
  end

  @impl Active
  def mob_cast(%MobState{} = caster, {:unit, type, id}, level, definition, _row),
    do: strike(caster, {type, id}, level, definition)

  defp strike(caster, target, level, definition) do
    Combat.execute_skill_attack(
      caster,
      target,
      [
        skill_id: definition.id,
        skill_level: level,
        hit_divisions: Definition.hit_count_at_level(definition, level),
        ignore_flee: definition.ignore_flee,
        skip_range: true,
        skip_crit: true
      ] ++ mode_opts(GameMode.mode(), caster, level)
    )
  end

  defp mode_opts(:renewal, _caster, level), do: [skill_ratio: 100 * level]

  defp mode_opts(:pre_renewal, caster, _level),
    do: [skill_ratio: 100, post_element_atk: {kunai_atk(caster), :neutral}]

  defp kunai_atk(%PlayerState{stats: stats}),
    do: 3 * Map.get(stats.modifiers.equipment, :ammo_atk, 0)

  defp kunai_atk(_caster), do: 0
end
