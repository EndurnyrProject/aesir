defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcBarrier do
  @moduledoc "Barrier holds the caster in a protective stance for 15 seconds in both modes."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 204,
    name: :npc_barrier,
    display_name: "Barrier",
    max_level: 1,
    requires: [],
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :magic,
    is_npc: true,
    hit: :normal,
    duration: [15_000],
    status: :sc_barrier

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.StatusCast

  @behaviour Active

  @impl Active
  defdelegate cast(caster, target, level, definition), to: StatusCast
end
