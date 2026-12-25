defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlSwoo do
  @moduledoc "Slows a monster for one second per level, or a fifth of that time if it resists statuses. A repeat ends Eswoo and stuns the caster."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 470,
    name: :sl_swoo,
    requires: [],
    status: :sc_swoo,
    display_name: "Eswoo",
    max_level: 7,
    target_type: :target_enemy,
    damage_kind: :magic,
    range: 9,
    sp_cost: [75, 65, 55, 45, 35, 25, 15],
    duration: [1_000, 2_000, 3_000, 4_000, 5_000, 6_000, 7_000],
    cast_time: [renewal: List.duplicate(800, 7), pre_renewal: List.duplicate(1_000, 7)],
    fixed_cast_time: [renewal: List.duplicate(200, 7), pre_renewal: []],
    after_cast_delay: List.duplicate(500, 7)

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.EsSpell

  @behaviour Active

  @impl Active
  defdelegate cast(caster, target, level, definition), to: EsSpell, as: :cast_breakable_status
end
