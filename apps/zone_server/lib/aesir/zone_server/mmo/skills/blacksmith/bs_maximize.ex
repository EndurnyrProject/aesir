defmodule Aesir.ZoneServer.Mmo.Skills.Blacksmith.BsMaximize do
  @moduledoc """
  Maximize Power (BS_MAXIMIZE). Toggles maximum weapon damage: while active every
  weapon hit rolls its top damage, natural SP regeneration stops, and one SP drains
  every level seconds for players and Homunculi. A monster's toggle lasts ten
  seconds without upkeep. Casting again ends it. Costs 10 SP for casters who
  spend SP on skills.

  Renewal and pre-renewal agree.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 114,
    name: :bs_maximize,
    requires: [],
    display_name: "Maximize Power",
    max_level: 5,
    target_type: :self,
    sp_cost: [10],
    duration: [1_000, 2_000, 3_000, 4_000, 5_000],
    status: :sc_maximizepower,
    toggleable: true

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.CastConditions
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter

  @behaviour Active

  @impl Active
  def cast(caster, target, level, definition) do
    {source_type, caster_id} = CastConditions.caster_ref(caster)
    {type, id} = Active.target_unit_ref(caster, target)

    upkeep =
      if type == :mob, do: [], else: [tick: Definition.table_at_level(definition.duration, level)]

    params =
      if source_type == :player,
        do: upkeep,
        else: [caster_id: caster_id, source_type: source_type, val1: level] ++ upkeep

    outcome = StatusInterpreter.toggle_status(type, id, :sc_maximizepower, params)
    Effect.show(caster, target, level, definition, outcome)
    {:ok, caster}
  end
end
