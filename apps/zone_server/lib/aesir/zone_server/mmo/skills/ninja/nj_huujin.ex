defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjHuujin do
  @moduledoc """
  Wind Blade strikes one enemy with `div(level, 2) + 1` wind magic divisions.
  Each division deals 150% MATK in renewal and 100% in pre-renewal. It does not
  echo under Double Casting.

  Renewal has a fixed cast component and no after-cast delay. Pre-renewal
  casts with variable time alone and locks the caster for one second afterwards.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 540,
    name: :nj_huujin,
    shows_own_effect: true,
    hit: :multi_hit,
    display_name: "Wind Blade",
    requires: [],
    max_level: 10,
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: :magic,
    element: :wind,
    range: 9,
    hit_count: Enum.map(1..10, &(div(&1, 2) + 1)),
    sp_cost: Enum.to_list(12..30//2),
    cast_time: [
      renewal: Enum.to_list(800..4400//400),
      pre_renewal: Enum.to_list(1000..5500//500)
    ],
    fixed_cast_time: [renewal: Enum.to_list(200..1100//100), pre_renewal: []],
    after_cast_delay: [renewal: [], pre_renewal: List.duplicate(1_000, 10)]

  alias Aesir.Commons.GameMode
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
             skill_ratio: skill_ratio(GameMode.mode()),
             hit_divisions: Definition.hit_count_at_level(definition, level),
             element: definition.element,
             skip_range: true
           ) do
      {:ok, caster}
    end
  end

  defp skill_ratio(:renewal), do: 150
  defp skill_ratio(:pre_renewal), do: 100
end
