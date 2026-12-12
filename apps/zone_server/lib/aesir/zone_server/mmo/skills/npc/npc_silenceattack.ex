defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcSilenceattack do
  @moduledoc """
  Silence Attack (NPC_SILENCEATTACK). Mob-only weapon strike that can silence.

  100% weapon damage, neutral element, no crit, cast at the mob's configured
  skill range. On a connecting hit it applies `sc_silence` with no explicit
  duration, falling back to the status definition's own duration.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    shows_own_effect: true,
    id: 178,
    name: :npc_silenceattack,
    requires: [],
    display_name: "Silence Attack",
    max_level: 10,
    duration: [renewal: List.duplicate(18_000, 10), pre_renewal: List.duplicate(30_000, 10)],
    duration2: [renewal: List.duplicate(18_000, 5), pre_renewal: List.duplicate(30_000, 5)],
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: :weapon,
    element: :neutral,
    is_npc: true

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skills.Npc.StatusStrike

  @behaviour Active

  @impl Active
  def cast(caster, {:unit, target_id}, level, definition),
    do: StatusStrike.cast(caster, target_id, level, definition, :sc_silence)
end
