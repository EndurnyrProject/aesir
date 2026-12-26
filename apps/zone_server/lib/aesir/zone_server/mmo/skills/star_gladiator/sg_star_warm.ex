defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgStarWarm do
  @moduledoc "Warmth of the Stars follows the caster and strikes nearby enemies."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 430,
    name: :sg_star_warm,
    display_name: "Warmth of the Stars",
    max_level: 3,
    target_type: :self,
    damage_type: :no_damage,
    damage_splash: true,
    range: 1,
    element: :weapon,
    splash_radius: 1,
    knockback: 2,
    status: :sc_warm,
    effect_source: :none,
    duration: [10_000, 20_000, 60_000],
    sp_cost: [10, 10, 10],
    requires: []

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Ground
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.Warmth

  @behaviour Active
  @behaviour Ground

  @impl Active
  def castend_requirement(player, target, level, definition),
    do: Warmth.requirement(player, :star, target, level, definition)

  @impl Active
  defdelegate cast(caster, target, level, definition), to: Warmth

  @impl Ground
  defdelegate on_place(group), to: Warmth

  @impl Ground
  defdelegate on_interval(group, now), to: Warmth

  @impl Ground
  defdelegate on_expire(group), to: Warmth
end
