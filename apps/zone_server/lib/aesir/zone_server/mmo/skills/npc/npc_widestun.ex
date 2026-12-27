defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcWidestun do
  @moduledoc """
  Wide Stun affects enemies around the targeted unit. Before resistance,
  it lasts 4_500 ms in renewal and 5_000 ms in pre-renewal.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 678,
    name: :npc_widestun,
    display_name: "Wide Stun",
    max_level: 5,
    requires: [],
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :none,
    is_npc: true,
    damage_splash: true,
    splash_radius: [2, 5, 8, 11, 14],
    duration2: [renewal: List.duplicate(4_500, 5), pre_renewal: List.duplicate(5_000, 5)],
    status: :sc_stun

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skills.Npc.WideAilment

  @behaviour Active

  @impl Active
  defdelegate cast(caster, target, level, definition), to: WideAilment
end
