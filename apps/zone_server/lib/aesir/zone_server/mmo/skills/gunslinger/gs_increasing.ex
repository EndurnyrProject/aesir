defmodule Aesir.ZoneServer.Mmo.Skills.Gunslinger.GsIncreasing do
  @moduledoc """
  Increasing Accuracy (GS_INCREASING) starts SC_INCREASING for 60 s; recasting
  refreshes it. 30 SP and 4 coins, no cast time, 1 s delay in both modes.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 506,
    name: :gs_increasing,
    requires: [],
    display_name: "Increasing Accuracy",
    max_level: 1,
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :weapon,
    status: :sc_increasing,
    sp_cost: [30],
    sphere_cost: [4],
    after_cast_delay: [1000],
    duration: [60_000]

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.CastConditions
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter

  @behaviour Active

  @impl Active
  def cast(caster, target, level, definition) do
    {source_type, caster_id} = CastConditions.caster_ref(caster)
    {target_type, target_id} = Active.target_unit_ref(caster, target)

    params = [
      val1: level,
      caster_id: caster_id,
      source_type: source_type,
      duration: Definition.table_at_level(definition.duration, level)
    ]

    started = StatusInterpreter.apply_status(target_type, target_id, :sc_increasing, params)
    Effect.show(caster, {:unit, {target_type, target_id}}, level, definition, started)
    {:ok, caster}
  end
end
