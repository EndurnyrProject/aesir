defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlKaahi do
  @moduledoc """
  Kaahi (SL_KAAHI). For 350 s, every normal attack aimed at a target the Ka- rule
  accepts (`Skill.KaSpell`) makes it pay `5 * level` SP for up to `200 * level`
  HP before the hit lands.

  Range 9, 30 SP, no cast time. Classic adds a 0.5 s delay.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 463,
    name: :sl_kaahi,
    requires: [],
    status: :sc_kaahi,
    display_name: "Kaahi",
    max_level: 7,
    target_type: :target_ally,
    damage_kind: :magic,
    range: 9,
    sp_cost: List.duplicate(30, 7),
    duration: List.duplicate(350_000, 7),
    after_cast_delay: [renewal: [], pre_renewal: List.duplicate(500, 7)]

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.KaSpell

  @behaviour Active

  @impl Active
  defdelegate cast(caster, target, level, definition), to: KaSpell

  @impl Active
  defdelegate cast_at_skill_unit(caster, target, level, definition), to: KaSpell
end
