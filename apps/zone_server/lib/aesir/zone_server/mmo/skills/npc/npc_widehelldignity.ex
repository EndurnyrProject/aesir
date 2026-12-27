defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcWidehelldignity do
  @moduledoc "Hell Dignity inflicts Hell Power on enemies within fourteen cells for three minutes."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 684,
    name: :npc_widehelldignity,
    display_name: "Hell Dignity",
    max_level: 1,
    requires: [],
    is_npc: true,
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :none,
    damage_splash: true,
    splash_radius: 14,
    duration2: [180_000],
    status: :sc_hellpower

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skills.Npc.WideAilment

  @behaviour Active

  @impl Active
  defdelegate cast(caster, target, level, definition), to: WideAilment
end
