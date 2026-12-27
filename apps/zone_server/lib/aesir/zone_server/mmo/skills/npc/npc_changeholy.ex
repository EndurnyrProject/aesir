defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcChangeholy do
  @moduledoc "Changes the caster's defense to holy at a random level for 30 minutes in both modes."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 167,
    name: :npc_changeholy,
    display_name: "Holy Attribute Change",
    max_level: 1,
    requires: [],
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :magic,
    hit: :normal,
    element: :holy,
    is_npc: true,
    duration: [1_800_000],
    status: :sc_elementalchange

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.StatusCast

  @behaviour Active

  @impl Active
  defdelegate cast(caster, target, level, definition), to: StatusCast, as: :cast_element
end
