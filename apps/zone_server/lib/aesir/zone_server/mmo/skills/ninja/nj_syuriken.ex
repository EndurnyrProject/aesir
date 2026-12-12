defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjSyuriken do
  @moduledoc """
  Throw Shuriken throws one Shuriken, consumed hit or miss.

  Renewal strikes for `100 + 5 * level` percent and never misses; a player adds
  three mastery ATK per Shuriken Training level. Pre-renewal strikes for 100
  percent and can miss: after the attribute step it adds `4 * level` ATK, plus
  three per Shuriken Training level and the Shuriken's full ATK for a player,
  then takes the whole damage as neutral again, so a missed throw still deals
  that flat ATK.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 523,
    name: :nj_syuriken,
    shows_own_effect: true,
    display_name: "Throw Shuriken",
    max_level: 10,
    requires: [],
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: :weapon,
    range: 9,
    element: :weapon,
    require_ammo: [:shuriken],
    ammo_qty: List.duplicate(1, 10),
    sp_cost: [renewal: List.duplicate(5, 10), pre_renewal: List.duplicate(2, 10)],
    ignore_flee: [renewal: true, pre_renewal: false],
    ignore_atk_card: [renewal: false, pre_renewal: true]

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats, as: PlayerStats

  @behaviour Active

  @shuriken_training 522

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

  defp mode_opts(:renewal, caster, level),
    do: [skill_ratio: 100 + 5 * level, mastery_atk_bonus: training_atk(caster)]

  defp mode_opts(:pre_renewal, caster, level),
    do: [skill_ratio: 100, post_element_atk: {4 * level + player_atk(caster), :neutral}]

  defp training_atk(%PlayerState{stats: stats}),
    do: 3 * PlayerStats.skill_level(stats, @shuriken_training)

  defp training_atk(_caster), do: 0

  defp player_atk(%PlayerState{stats: stats} = caster),
    do: training_atk(caster) + Map.get(stats.modifiers.equipment, :ammo_atk, 0)

  defp player_atk(_caster), do: 0
end
