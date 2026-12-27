defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcWidestone do
  @moduledoc """
  Wide Petrify affects enemies around the targeted unit. Before resistance,
  it lasts 17_000 ms in renewal and 20_000 ms in pre-renewal. The first 100 ms are spent petrifying.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 666,
    name: :npc_widestone,
    display_name: "Wide Petrify",
    max_level: 5,
    requires: [],
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :none,
    is_npc: true,
    damage_splash: true,
    splash_radius: [2, 5, 8, 11, 14],
    duration: List.duplicate(100, 5),
    duration2: [renewal: List.duplicate(17_000, 5), pre_renewal: List.duplicate(20_000, 5)],
    status: :sc_stonewait

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skills.Npc.WideAilment

  @behaviour Active

  @impl Active
  defdelegate cast(caster, target, level, definition), to: WideAilment
end
