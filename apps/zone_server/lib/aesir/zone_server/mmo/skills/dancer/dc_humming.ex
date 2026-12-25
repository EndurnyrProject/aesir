defmodule Aesir.ZoneServer.Mmo.Skills.Dancer.DcHumming do
  @moduledoc """
  Focus Ballet (DC_HUMMING). A dance raising HIT for the caster's party in range,
  needing an instrument or whip.

  Renewal: HIT 4 per level, a 1 s cast plus 0.3 s fixed, a 0.3 s delay, a 20 s
  cooldown, and 3 minutes within 15 cells. Pre-renewal: HIT 1 plus 2 per level plus
  DEX/10 plus Dancing Lesson read from the performer at cast, an instant cast, no
  cooldown and a 1-minute 7x7 field. Everyone inside, the performer only under
  the Bard and Dancer link, receives the buff, which lingers 20 seconds after
  leaving; the performer pays 1 SP every 5 seconds.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 327,
    name: :dc_humming,
    effect_source: [renewal: :caster, pre_renewal: :none],
    cast_cancel: [renewal: false, pre_renewal: true],
    display_name: "Focus Ballet",
    max_level: 10,
    target_type: :self,
    damage_type: :no_damage,
    range: 15,
    sp_cost: [renewal: Enum.to_list(33..60//3), pre_renewal: Enum.to_list(22..40//2)],
    duration: [renewal: List.duplicate(180_000, 10), pre_renewal: List.duplicate(60_000, 10)],
    duration2: List.duplicate(20_000, 10),
    cast_time: [renewal: List.duplicate(1_000, 10), pre_renewal: []],
    fixed_cast_time: [renewal: List.duplicate(300, 10), pre_renewal: []],
    after_cast_delay: [renewal: List.duplicate(300, 10), pre_renewal: []],
    cooldown: [renewal: List.duplicate(20_000, 10), pre_renewal: []],
    require_weapon: [:musical, :whip],
    damage_kind: :misc

  use Aesir.ZoneServer.Mmo.Skill.Performance

  @lesson_id 323

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Performance
  alias Aesir.ZoneServer.Mmo.Skill.Performance.Caster

  @impl Active
  def cast(caster, :self, level, definition) do
    Performance.perform(caster, definition, level, :sc_humming, params(caster, level),
      kind: :dance,
      reach: :everyone,
      linger_ms: 20_000,
      upkeep: 5,
      lesson_level: Caster.lesson_level(caster, @lesson_id)
    )
  end

  defp params(caster, level) do
    case GameMode.mode() do
      :renewal ->
        [val1: level]

      :pre_renewal ->
        hit =
          1 + 2 * level + div(Caster.stat(caster, :dex), 10) +
            Caster.lesson_level(caster, @lesson_id)

        [val1: level, val2: hit]
    end
  end
end
