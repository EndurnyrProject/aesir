defmodule Aesir.ZoneServer.Mmo.Skills.Ensemble.BdDrumbattlefield do
  @moduledoc """
  Battle Theme (BD_DRUMBATTLEFIELD). An ensemble raising the party's ATK and DEF.

  Renewal: cast, fixed cast, delay, cooldown, SP, and duration as declared, applied
  as a party buff within its area. Pre-renewal: an instant cast with no cooldown
  for the classic SP. An adjacent partner is required for a stationary 9x9,
  1-minute field. Party occupants other than the performers receive the effect
  only while inside; each performer pays 1 SP every 3 seconds.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 309,
    name: :bd_drumbattlefield,
    shows_own_effect: true,
    effect_source: [renewal: :caster, pre_renewal: :none],
    cast_cancel: [renewal: false, pre_renewal: true],
    display_name: "Drum of the Battlefield",
    max_level: 5,
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :misc,
    hit_count: 1,
    splash_radius: 15,
    sp_cost: [renewal: [50, 54, 58, 62, 66], pre_renewal: Enum.to_list(40..60//5)],
    duration: [renewal: List.duplicate(180_000, 5), pre_renewal: List.duplicate(60_000, 5)],
    duration2: List.duplicate(60_000, 5),
    cast_time: [renewal: List.duplicate(1_000, 5), pre_renewal: []],
    fixed_cast_time: [renewal: List.duplicate(500, 5), pre_renewal: []],
    after_cast_delay: [renewal: List.duplicate(300, 5), pre_renewal: []],
    cooldown: [renewal: List.duplicate(20_000, 5), pre_renewal: []],
    require_weapon: [:musical, :whip]

  use Aesir.ZoneServer.Mmo.Skill.Ensemble

  alias Aesir.ZoneServer.Mmo.Skill.Ensemble.Perform

  @impl true
  def cast(caster, _target, level, definition) do
    Perform.perform(caster, definition, level, :sc_drumbattle, fn lv -> [val1: lv] end,
      scope: :party
    )
  end
end
