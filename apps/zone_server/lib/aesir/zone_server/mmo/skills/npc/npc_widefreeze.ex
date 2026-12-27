defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcWidefreeze do
  @moduledoc """
  Wide Freeze affects enemies around the targeted unit. Before resistance,
  it lasts 27_000 ms in renewal and 12_000 ms in pre-renewal.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 664,
    name: :npc_widefreeze,
    display_name: "Wide Freeze",
    max_level: 5,
    requires: [],
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :none,
    is_npc: true,
    damage_splash: true,
    splash_radius: [2, 5, 8, 11, 14],
    duration2: [renewal: List.duplicate(27_000, 5), pre_renewal: List.duplicate(12_000, 5)],
    status: :sc_freeze

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skills.Npc.WideAilment

  @behaviour Active

  @impl Active
  defdelegate cast(caster, target, level, definition), to: WideAilment
end
