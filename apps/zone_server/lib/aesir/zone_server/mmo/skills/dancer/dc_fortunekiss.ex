defmodule Aesir.ZoneServer.Mmo.Skills.Dancer.DcFortunekiss do
  @moduledoc """
  Lady Luck (DC_FORTUNEKISS). A dance raising critical for the caster's party in
  range, needing an instrument or whip.

  Renewal: critical 1 per level and critical damage 2 per level percent (read by
  the physical damage pipeline as a critical damage rate), a 1 s
  cast plus 0.3 s fixed, a 0.3 s delay, a 20 s cooldown, and 3 minutes within 15
  cells. Pre-renewal: critical 10 plus level plus LUK/10 plus Dancing Lesson/2
  read from the performer at cast with no critical damage bonus, an instant cast,
  no cooldown and a 2-minute 7x7 field. Everyone inside, the performer only
  under the Bard and Dancer link, receives the buff, which lingers 20 seconds
  after leaving; the performer pays 1 SP every 4 seconds.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 329,
    name: :dc_fortunekiss,
    effect_source: [renewal: :caster, pre_renewal: :none],
    cast_cancel: [renewal: false, pre_renewal: true],
    display_name: "Lady Luck",
    max_level: 10,
    target_type: :self,
    damage_type: :no_damage,
    range: 15,
    sp_cost: [renewal: Enum.to_list(40..85//5), pre_renewal: Enum.to_list(43..70//3)],
    duration: [renewal: List.duplicate(180_000, 10), pre_renewal: List.duplicate(120_000, 10)],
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
  alias Aesir.ZoneServer.Mmo.Skill
  alias Aesir.ZoneServer.Mmo.Skill.Performance
  alias Aesir.ZoneServer.Mmo.Skill.Performance.Caster

  @impl Skill.Active
  def cast(caster, :self, level, definition) do
    Performance.perform(caster, definition, level, :sc_fortunekiss, params(caster, level),
      kind: :dance,
      reach: :everyone,
      linger_ms: 20_000,
      upkeep: 4,
      lesson_level: Caster.lesson_level(caster, @lesson_id)
    )
  end

  defp params(caster, level) do
    case GameMode.mode() do
      :renewal ->
        [val1: level]

      :pre_renewal ->
        critical =
          10 + level + div(Caster.stat(caster, :luk), 10) +
            div(Caster.lesson_level(caster, @lesson_id), 2)

        [val1: level, val2: critical]
    end
  end
end
