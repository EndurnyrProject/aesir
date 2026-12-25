defmodule Aesir.ZoneServer.Mmo.Skills.Knight.KnOnehand do
  @moduledoc """
  A linked Knight with Two-Hand Quicken 10 can spend 100 SP to quicken a
  one-handed sword for five minutes. Renewal grants a fixed attack speed
  bonus; classic reduces attack motion by a percentage.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 495,
    name: :kn_onehand,
    display_name: "One-Hand Quicken",
    requires: [],
    status: :sc_onehand,
    max_level: 1,
    target_type: :self,
    require_weapon: [:one_handed_sword],
    sp_cost: [100],
    duration: [300_000],
    spirit_skill: true

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter

  @behaviour Active

  @impl Active
  def cast(caster, _target, level, definition) do
    unit_type = caster.__struct__.get_unit_type(caster)
    unit_id = caster.__struct__.get_unit_id(caster)
    duration = Definition.table_at_level(definition.duration, level)

    outcome =
      StatusInterpreter.apply_status(unit_type, unit_id, definition.status,
        val1: level,
        caster_id: unit_id,
        duration: duration
      )

    Effect.show(caster, :self, level, definition, outcome)
    {:ok, caster}
  end
end
