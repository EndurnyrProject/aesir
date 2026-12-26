defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgSunComfort do
  @moduledoc "Comfort of the Sun grants a temporary def2 bonus."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 431,
    name: :sg_sun_comfort,
    display_name: "Comfort of the Sun",
    max_level: 4,
    target_type: :self,
    damage_kind: :magic,
    damage_type: :no_damage,
    status: :sc_sun_comfort,
    effect_source: :none,
    sp_cost: [70, 60, 50, 40],
    duration: [80_000, 160_000, 240_000, 320_000],
    after_cast_delay: [renewal: [], pre_renewal: [1000, 1000, 1000, 1000]],
    requires: []

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.Comfort
  @behaviour Active

  @impl Active
  def begin_attempt(caster, _, _, _), do: Comfort.begin_attempt(caster, :sun)

  @impl Active
  def cast(caster, _, level, definition), do: Comfort.cast(caster, level, definition, 2)
end
