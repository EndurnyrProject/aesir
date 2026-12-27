defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcChangefire do
  @moduledoc "Changes the caster's defense to fire at a random level for 30 minutes in both modes."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 164,
    name: :npc_changefire,
    display_name: "Fire Attribute Change",
    max_level: 1,
    requires: [],
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :magic,
    hit: :normal,
    element: :fire,
    is_npc: true,
    duration: [1_800_000],
    status: :sc_elementalchange

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.StatusCast

  @behaviour Active

  @impl Active
  defdelegate cast(caster, target, level, definition), to: StatusCast, as: :cast_element
end
