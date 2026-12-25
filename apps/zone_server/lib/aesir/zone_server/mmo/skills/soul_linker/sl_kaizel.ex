defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlKaizel do
  @moduledoc """
  Kaizel (SL_KAIZEL). For 30 minutes, a target the Ka- rule accepts
  (`Skill.KaSpell`) stands back up when it dies, at 10% of its max HP per level
  and under Kyrie Eleison 10 for 2 s (`duration2`).

  Range 9, 120 down to 60 SP. DEX does not shorten the cast: 3.6 down to 2 s plus
  0.9 down to 0.5 s fixed in renewal, 4.5 down to 1.5 s in classic. Renewal
  refuses it on GvG and battleground maps.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 462,
    name: :sl_kaizel,
    requires: [],
    status: :sc_kaizel,
    display_name: "Kaizel",
    max_level: 7,
    target_type: :target_ally,
    damage_kind: :magic,
    range: 9,
    sp_cost: [120, 110, 100, 90, 80, 70, 60],
    duration: List.duplicate(1_800_000, 7),
    duration2: List.duplicate(2_000, 7),
    ignore_dex: true,
    cast_time: [
      renewal: [3_600, 3_200, 2_800, 2_400, 2_000, 2_000, 2_000],
      pre_renewal: [4_500, 4_000, 3_500, 3_000, 2_500, 2_000, 1_500]
    ],
    fixed_cast_time: [renewal: [900, 800, 700, 600, 500, 500, 500], pre_renewal: []]

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.KaSpell

  @behaviour Active

  @impl Active
  defdelegate cast(caster, target, level, definition), to: KaSpell

  @impl Active
  defdelegate cast_at_skill_unit(caster, target, level, definition), to: KaSpell
end
