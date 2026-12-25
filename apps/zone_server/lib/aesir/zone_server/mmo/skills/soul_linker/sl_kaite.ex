defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlKaite do
  @moduledoc """
  Kaite (SL_KAITE). A target the Ka- rule accepts (`Skill.KaSpell`) sends the
  next spell back to its caster, or the next two from level 5, for one to ten
  minutes.

  Range 9, 70 SP. Classic casts in 6 s at level 1 down to 3 s at level 7; renewal
  splits the same time into 80% variable and 20% fixed.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 465,
    name: :sl_kaite,
    requires: [],
    status: :sc_kaite,
    display_name: "Kaite",
    max_level: 7,
    target_type: :target_ally,
    damage_kind: :magic,
    range: 9,
    sp_cost: List.duplicate(70, 7),
    duration: [60_000, 120_000, 180_000, 240_000, 300_000, 360_000, 600_000],
    cast_time: [
      renewal: [4_800, 4_400, 4_000, 3_600, 3_200, 2_800, 2_400],
      pre_renewal: [6_000, 5_500, 5_000, 4_500, 4_000, 3_500, 3_000]
    ],
    fixed_cast_time: [
      renewal: [1_200, 1_100, 1_000, 900, 800, 700, 600],
      pre_renewal: []
    ]

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.KaSpell

  @behaviour Active

  @impl Active
  defdelegate cast(caster, target, level, definition), to: KaSpell

  @impl Active
  defdelegate cast_at_skill_unit(caster, target, level, definition), to: KaSpell
end
