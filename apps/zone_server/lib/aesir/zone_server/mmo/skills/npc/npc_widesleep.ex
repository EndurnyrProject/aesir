defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcWidesleep do
  @moduledoc """
  Wide Sleep affects enemies around the targeted unit. Before resistance,
  it lasts 18_000 ms in renewal and 30_000 ms in pre-renewal.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 668,
    name: :npc_widesleep,
    display_name: "Wide Sleep",
    max_level: 5,
    requires: [],
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :none,
    is_npc: true,
    damage_splash: true,
    splash_radius: [2, 5, 8, 11, 14],
    duration2: [renewal: List.duplicate(18_000, 5), pre_renewal: List.duplicate(30_000, 5)],
    status: :sc_sleep

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skills.Npc.WideAilment

  @behaviour Active

  @impl Active
  defdelegate cast(caster, target, level, definition), to: WideAilment
end
