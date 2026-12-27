defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcAntimagic do
  @moduledoc """
  Anti Magic reduces magic damage and increases weapon damage in both modes.
  Levels 6 through 10 repeat the first five strengths for only two seconds.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 676,
    name: :npc_antimagic,
    display_name: "Anti Magic",
    max_level: 5,
    requires: [],
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :magic,
    is_npc: true,
    duration: List.duplicate(30_000, 5) ++ List.duplicate(2_000, 5),
    status: :sc_armorchange

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.ArmorChange

  @behaviour Active

  @impl Active
  defdelegate cast(caster, target, level, definition), to: ArmorChange
end
