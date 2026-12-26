defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgStarComfort do
  @moduledoc "Comfort of the Stars grants a temporary aspd bonus."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 433,
    name: :sg_star_comfort,
    display_name: "Comfort of the Stars",
    max_level: 4,
    target_type: :self,
    damage_kind: :magic,
    damage_type: :no_damage,
    status: :sc_star_comfort,
    effect_source: :none,
    sp_cost: [70, 60, 50, 40],
    duration: [80_000, 160_000, 240_000, 320_000],
    after_cast_delay: [renewal: [], pre_renewal: [1000, 1000, 1000, 1000]],
    requires: []

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.Comfort
  @behaviour Active

  @impl Active
  def begin_attempt(caster, _, _, _), do: Comfort.begin_attempt(caster, :star)

  @impl Active
  def cast(caster, _, level, definition), do: Comfort.cast(caster, level, definition, 1)
end
