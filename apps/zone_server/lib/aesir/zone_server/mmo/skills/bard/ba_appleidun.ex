defmodule Aesir.ZoneServer.Mmo.Skills.Bard.BaAppleidun do
  @moduledoc """
  The Apple of Idun (BA_APPLEIDUN). A song raising max HP for the caster's
  party in range, needing an instrument or whip.

  Renewal: max HP 9 plus level percent (20 at level 10) with healing over time,
  a 1 s cast plus 0.3 s fixed, a 0.3 s delay, a 20 s cooldown, and 3 minutes
  within 15 cells. Pre-renewal: max HP 5 plus 2 per level plus VIT/10 plus
  Musical Lesson/2 percent read from the performer at cast, an instant cast, no
  cooldown and a 3-minute 7x7 field. Everyone inside receives the buff, which
  lingers for 20 seconds after leaving; the performer pays 1 SP every 6 seconds.
  The field heals occupants every 6 seconds for 30 plus 5 per level plus VIT/2
  plus 5 per Musical Lesson level. Buff and heal reach the performer only under
  the Bard and Dancer link.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 322,
    name: :ba_appleidun,
    effect_source: [renewal: :caster, pre_renewal: :none],
    ignore_heal_power: true,
    ignore_target_heal_rate: true,
    no_heal_matk: true,
    cast_cancel: [renewal: false, pre_renewal: true],
    display_name: "The Apple of Idun",
    max_level: 10,
    target_type: :self,
    damage_type: :no_damage,
    range: 15,
    sp_cost: Enum.to_list(40..85//5),
    duration: List.duplicate(180_000, 10),
    duration2: List.duplicate(20_000, 10),
    cast_time: [renewal: List.duplicate(1_000, 10), pre_renewal: []],
    fixed_cast_time: [renewal: List.duplicate(300, 10), pre_renewal: []],
    after_cast_delay: [renewal: List.duplicate(300, 10), pre_renewal: []],
    cooldown: [renewal: List.duplicate(20_000, 10), pre_renewal: []],
    require_weapon: [:musical, :whip],
    damage_kind: :misc

  use Aesir.ZoneServer.Mmo.Skill.Performance

  @lesson_id 315

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat.SkillHeal
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Learned
  alias Aesir.ZoneServer.Mmo.Skill.Performance
  alias Aesir.ZoneServer.Mmo.Skill.Performance.Caster

  @behaviour SkillHeal

  @doc """
  The field heal's base: pre-renewal 30 plus 5 per level plus VIT/2, plus 5 per
  Musical Lesson level of a player performer. Renewal heals the Heal base.
  """
  @impl SkillHeal
  def heal_base(healer, level) do
    if GameMode.mode() == :pre_renewal do
      lessons =
        if healer.player?, do: 5 * Learned.learned_level(healer.learned, @lesson_id), else: 0

      30 + 5 * level + div(healer.vit, 2) + lessons
    end
  end

  @impl Active
  def cast(caster, :self, level, definition) do
    Performance.perform(caster, definition, level, :sc_appleidun, status_params(caster, level),
      kind: :song,
      reach: :everyone,
      linger_ms: 20_000,
      upkeep: 6,
      lesson_level: Caster.lesson_level(caster, @lesson_id),
      tick: :idun_heal,
      tick_interval: 6_000,
      caster_vit: Caster.stat(caster, :vit)
    )
  end

  # Renewal's val3 is the potion recovery term item heals read.
  defp status_params(caster, level) do
    case GameMode.mode() do
      :renewal -> [val2: hp_rate(caster, level), val3: 2 * level]
      :pre_renewal -> [val2: hp_rate(caster, level)]
    end
  end

  defp hp_rate(caster, level) do
    case GameMode.mode() do
      :renewal ->
        min(9 + level, 20)

      :pre_renewal ->
        5 + 2 * level + div(Caster.stat(caster, :vit), 10) +
          div(Caster.lesson_level(caster, @lesson_id), 2)
    end
  end
end
