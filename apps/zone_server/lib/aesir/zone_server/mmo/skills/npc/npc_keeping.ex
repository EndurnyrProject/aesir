defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcKeeping do
  @moduledoc "Keeping holds the caster in a defensive stance for 30 seconds in both modes."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 201,
    name: :npc_keeping,
    display_name: "Keeping",
    max_level: 1,
    requires: [],
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :none,
    is_npc: true,
    hit: :normal,
    duration: [30_000],
    status: :sc_keeping

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.StatusCast

  @behaviour Active

  @impl Active
  defdelegate cast(caster, target, level, definition), to: StatusCast
end
