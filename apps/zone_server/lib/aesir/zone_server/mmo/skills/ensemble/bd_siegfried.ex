defmodule Aesir.ZoneServer.Mmo.Skills.Ensemble.BdSiegfried do
  @moduledoc """
  Acoustic Rhythm (BD_SIEGFRIED). An ensemble raising the party's elemental resistances.

  Renewal: cast, fixed cast, delay, cooldown, SP, and duration as declared, applied
  as a party buff within its area. Pre-renewal: an instant cast with no cooldown
  for the classic SP. An adjacent partner maintains a stationary 9x9 field
  for one minute, with 1 SP upkeep every 3 seconds each. Party occupants, the
  caster only under the Bard and Dancer link, receive the effect and lose it
  immediately when leaving.

  Renewal grants 3% resistance to Water, Earth, Fire and Wind and 5% ailment
  resistance per level; pre-renewal grants `55 + 5 * level`% to every element
  but Neutral and `10 * level`% ailment resistance.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 313,
    name: :bd_siegfried,
    effect_source: [renewal: :caster, pre_renewal: :none],
    cast_cancel: [renewal: false, pre_renewal: true],
    display_name: "Acoustic Rhythm",
    max_level: 5,
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :misc,
    splash_radius: 15,
    hit_count: 1,
    sp_cost: [renewal: [40, 44, 48, 52, 56], pre_renewal: List.duplicate(20, 5)],
    duration: [renewal: List.duplicate(180_000, 5), pre_renewal: List.duplicate(60_000, 5)],
    duration2: List.duplicate(60_000, 5),
    cast_time: [renewal: List.duplicate(1_000, 5), pre_renewal: []],
    fixed_cast_time: [renewal: List.duplicate(500, 5), pre_renewal: []],
    after_cast_delay: [renewal: List.duplicate(300, 5), pre_renewal: []],
    cooldown: [renewal: List.duplicate(20_000, 5), pre_renewal: []],
    require_weapon: [:musical, :whip]

  use Aesir.ZoneServer.Mmo.Skill.Ensemble

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Ensemble.Perform

  @impl Active
  def cast(caster, _target, level, definition) do
    Perform.perform(
      caster,
      definition,
      level,
      :sc_siegfried,
      &params/1,
      scope: :party
    )
  end

  @doc "The status values an ensemble at `level` grants, by game mode."
  @spec params(pos_integer()) :: keyword()
  def params(level) do
    case GameMode.mode() do
      :renewal -> [val1: 3 * level, val2: 5 * level]
      :pre_renewal -> [val1: 55 + 5 * level, val2: 10 * level]
    end
  end
end
