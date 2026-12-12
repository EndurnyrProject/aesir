defmodule Aesir.ZoneServer.Mmo.Skills.Novice.NvTrickdead do
  @moduledoc """
  Play Dead (NV_TRICKDEAD). Toggles SC_TRICKDEAD on the caster.

  The caster feigns death; re-casting removes the status (the player stands
  back up). SC_TRICKDEAD has no duration (persistent toggle), so no params
  are passed.

  Renewal and pre-renewal both apply the toggle as a permanent status with no
  duration and no other side effect; the mechanic is not mode-gated.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 143,
    name: :nv_trickdead,
    shows_own_effect: true,
    status: :sc_trickdead,
    toggleable: true,
    display_name: "Play Dead",
    max_level: 1,
    target_type: :self,
    sp_cost: [5],
    quest_skill: true,
    quest_owner_job: :novice,
    damage_kind: :none

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter

  @behaviour Active

  @impl Active
  def cast(%{character_id: caster_id} = caster, :self, level, definition) do
    outcome = StatusInterpreter.toggle_status(:player, caster_id, :sc_trickdead, [])
    Effect.show(caster, :self, level, definition, outcome)
    {:ok, caster}
  end
end
