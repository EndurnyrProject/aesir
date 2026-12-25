defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlSka do
  @moduledoc "Raises a monster's soft defenses for ten seconds per level. A repeat stuns the caster and ends Eswoo without ending Eska."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 472,
    name: :sl_ska,
    requires: [],
    status: :sc_ska,
    display_name: "Eska",
    max_level: 3,
    target_type: :target_enemy,
    damage_kind: :magic,
    range: 9,
    sp_cost: [100, 80, 60],
    duration: [10_000, 20_000, 30_000],
    cast_time: [renewal: [2_400, 1_600, 800], pre_renewal: [3_000, 2_000, 1_000]],
    fixed_cast_time: [renewal: [600, 400, 200], pre_renewal: []],
    after_cast_delay: List.duplicate(500, 3)

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.EsSpell

  @behaviour Active

  @impl Active
  defdelegate cast(caster, target, level, definition), to: EsSpell, as: :cast_breakable_status
end
