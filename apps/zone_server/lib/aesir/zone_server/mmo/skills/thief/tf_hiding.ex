defmodule Aesir.ZoneServer.Mmo.Skills.Thief.TfHiding do
  @moduledoc """
  Hiding (TF_HIDING). Toggles SC_HIDING on the caster.

  SP 10, self-targeted. Re-casting removes the status; a fresh
  application lasts `30000 * level` ms.

  Renewal and pre-renewal agree: toggles Hiding for 30 s per level at 10 SP; recasting ends it.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 51,
    name: :tf_hiding,
    shows_own_effect: true,
    effect_level: :unleveled,
    requires: [],
    status: :sc_hiding,
    toggleable: true,
    display_name: "Hiding",
    max_level: 10,
    target_type: :self,
    sp_cost: List.duplicate(10, 10),
    allow_when_hidden: true,
    damage_kind: :none

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Caster
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter

  @behaviour Active

  @impl Active
  def cast(caster, {:unit, caster_id}, level, definition) do
    if Caster.for(caster).id(caster) == caster_id,
      do: cast(caster, :self, level, definition),
      else: {:error, :invalid_target}
  end

  def cast(caster, :self, level, definition) do
    adapter = Caster.for(caster)

    outcome =
      StatusInterpreter.toggle_status(
        adapter.unit_type(caster),
        adapter.id(caster),
        :sc_hiding,
        duration: 30_000 * level,
        val1: level,
        caster_id: adapter.id(caster)
      )

    Effect.show(caster, :self, level, definition, outcome)
    {:ok, caster}
  end
end
