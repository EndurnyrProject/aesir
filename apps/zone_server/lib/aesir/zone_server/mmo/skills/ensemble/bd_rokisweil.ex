defmodule Aesir.ZoneServer.Mmo.Skills.Ensemble.BdRokisweil do
  @moduledoc """
  Classical Pluck (BD_ROKISWEIL). An ensemble that blocks skill use in the area.

  Renewal: cast, fixed cast, delay, cooldown, SP, and duration as declared, applied
  to enemies within its area. Pre-renewal: an adjacent partner maintains a
  stationary 9x9 field for one minute, with 1 SP upkeep every 4 seconds each.
  All player and monster occupants, the partner and allies included, are
  skill-blocked only while inside, the caster only under the Bard and Dancer
  link; a blocked performer may still use Adaptation to end it.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 311,
    name: :bd_rokisweil,
    effect_source: [renewal: :caster, pre_renewal: :none],
    cast_cancel: [renewal: false, pre_renewal: true],
    display_name: "Roki's Weil",
    max_level: 1,
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :misc,
    splash_radius: 4,
    sp_cost: [renewal: [180], pre_renewal: [15]],
    duration: [renewal: [30_000], pre_renewal: [60_000]],
    duration2: [60_000],
    cast_time: [renewal: [3_000], pre_renewal: []],
    fixed_cast_time: [renewal: [1_000], pre_renewal: []],
    after_cast_delay: [renewal: [300], pre_renewal: []],
    cooldown: [renewal: [180_000], pre_renewal: []],
    require_weapon: [:musical, :whip]

  use Aesir.ZoneServer.Mmo.Skill.Ensemble

  alias Aesir.ZoneServer.Mmo.Skill
  alias Aesir.ZoneServer.Mmo.Skill.Ensemble.Perform

  @impl Skill.Active
  def cast(caster, _target, level, definition) do
    Perform.perform(caster, definition, level, :sc_rokisweil, fn _level -> [] end, scope: :enemy)
  end
end
