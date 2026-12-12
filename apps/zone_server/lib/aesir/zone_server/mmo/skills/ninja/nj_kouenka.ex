defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjKouenka do
  @moduledoc """
  Crimson Fire Petal strikes one enemy for 90% MATK per division in both modes,
  with one division per skill level. It casts as one direct spell and does not
  echo under Double Casting.

  Renewal has variable and fixed cast components. In pre-renewal the full cast
  is variable, taking 700 ms per level. Neither mode has an after-cast delay.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 534,
    name: :nj_kouenka,
    shows_own_effect: true,
    hit: :multi_hit,
    display_name: "Crimson Fire Petal",
    requires: [],
    max_level: 10,
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: :magic,
    element: :fire,
    range: 9,
    hit_count: Enum.to_list(1..10),
    sp_cost: Enum.to_list(18..36//2),
    cast_time: [
      renewal: [560, 1120, 1680, 2240, 2800, 3360, 3840, 4480, 5040, 5600],
      pre_renewal: Enum.to_list(700..7000//700)
    ],
    fixed_cast_time: [
      renewal: [140, 280, 420, 560, 700, 840, 960, 1120, 1260, 1400],
      pre_renewal: []
    ]

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition

  @behaviour Active

  @impl Active
  def cast(caster, {:unit, target}, level, definition) do
    with {:ok, _hit} <-
           Combat.execute_magic_attack(caster, target,
             skill_id: definition.id,
             skill_level: level,
             skill_ratio: 90,
             hit_divisions: Definition.hit_count_at_level(definition, level),
             element: definition.element,
             skip_range: true
           ) do
      {:ok, caster}
    end
  end
end
