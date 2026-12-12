defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjHyousensou do
  @moduledoc """
  Spear of Ice strikes one enemy for `level + 2` water magic divisions.
  Renewal deals 70% MATK per division plus two percentage points per level
  if the caster holds Hidden Water, even without its penalties. Pre-renewal
  deals 100% per division and ignores Hidden Water.

  Only renewal has a fixed cast component. Neither mode has an after-cast lock.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 537,
    name: :nj_hyousensou,
    shows_own_effect: true,
    hit: :multi_hit,
    display_name: "Spear of Ice",
    requires: [],
    max_level: 10,
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: :magic,
    element: :water,
    range: 9,
    hit_count: Enum.to_list(3..12),
    sp_cost: Enum.to_list(15..42//3),
    cast_time: [
      renewal: [560, 1120, 1680, 2240, 2800, 3360, 3840, 4480, 5040, 5600],
      pre_renewal: Enum.to_list(700..7000//700)
    ],
    fixed_cast_time: [
      renewal: [140, 280, 420, 560, 700, 840, 960, 1120, 1260, 1400],
      pre_renewal: []
    ]

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.CastConditions
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.StatusStorage

  @behaviour Active

  @impl Active
  def cast(caster, {:unit, target}, level, definition) do
    with {:ok, _hit} <-
           Combat.execute_magic_attack(caster, target,
             skill_id: definition.id,
             skill_level: level,
             skill_ratio: skill_ratio(caster, level, GameMode.mode()),
             hit_divisions: Definition.hit_count_at_level(definition, level),
             element: definition.element,
             skip_range: true
           ) do
      {:ok, caster}
    end
  end

  defp skill_ratio(_caster, _level, :pre_renewal), do: 100

  defp skill_ratio(caster, level, :renewal) do
    {type, id} = CastConditions.caster_ref(caster)
    if StatusStorage.has_status?(type, id, :sc_suiton), do: 70 + 2 * level, else: 70
  end
end
