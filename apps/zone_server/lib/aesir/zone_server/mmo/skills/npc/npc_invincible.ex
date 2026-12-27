defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcInvincible do
  @moduledoc "Invincible grants infinite defense and attack and speed bonuses for five minutes."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 685,
    name: :npc_invincible,
    display_name: "Invincible",
    max_level: 1,
    requires: [],
    is_npc: true,
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :none,
    hit: :normal,
    duration: [300_000],
    status: :sc_invincible

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.StatusCast

  @behaviour Active

  @impl Active
  defdelegate cast(caster, target, level, definition), to: StatusCast
end
