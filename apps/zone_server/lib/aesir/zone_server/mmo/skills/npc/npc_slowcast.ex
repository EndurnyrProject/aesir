defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcSlowcast do
  @moduledoc "Slow Cast penalizes enemy casting around the targeted unit for 30 seconds."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 672,
    name: :npc_slowcast,
    display_name: "Slow Cast",
    max_level: 5,
    requires: [],
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :none,
    is_npc: true,
    damage_splash: true,
    splash_radius: [2, 5, 8, 11, 14],
    duration2: [30_000],
    status: :sc_slowcast

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skills.Npc.WideAilment

  @behaviour Active

  @impl Active
  defdelegate cast(caster, target, level, definition), to: WideAilment
end
