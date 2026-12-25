defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlKaupe do
  @moduledoc """
  Kaupe (SL_KAUPE). Gives a target the Ka- rule accepts (`Skill.KaSpell`) a 33,
  66 or 100% chance to block one hit of any kind within ten minutes.

  Range 9, 20, 30 or 40 SP. Renewal casts in 0.4 s plus 0.1 s fixed; classic in
  0.5 s with a 0.5 s delay.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 464,
    name: :sl_kaupe,
    requires: [],
    status: :sc_kaupe,
    display_name: "Kaupe",
    max_level: 3,
    target_type: :target_ally,
    damage_kind: :magic,
    range: 9,
    sp_cost: [20, 30, 40],
    duration: List.duplicate(600_000, 3),
    cast_time: [renewal: List.duplicate(400, 3), pre_renewal: List.duplicate(500, 3)],
    fixed_cast_time: [renewal: List.duplicate(100, 3), pre_renewal: []],
    after_cast_delay: [renewal: [], pre_renewal: List.duplicate(500, 3)]

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.KaSpell

  @behaviour Active

  @impl Active
  defdelegate cast(caster, target, level, definition), to: KaSpell

  @impl Active
  defdelegate cast_at_skill_unit(caster, target, level, definition), to: KaSpell
end
