defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcMagicmirror do
  @moduledoc """
  Magic Mirror reflects damaging spells in both modes. Levels 6 through 10
  repeat the first five strengths for only two seconds.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 671,
    name: :npc_magicmirror,
    display_name: "Magic Mirror",
    max_level: 5,
    requires: [],
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :magic,
    is_npc: true,
    duration: List.duplicate(30_000, 5) ++ List.duplicate(2_000, 5),
    status: :sc_magicmirror

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.StatusCast

  @behaviour Active

  @impl Active
  defdelegate cast(caster, target, level, definition), to: StatusCast
end
