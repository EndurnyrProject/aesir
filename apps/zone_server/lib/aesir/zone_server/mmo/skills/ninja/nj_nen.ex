defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjNen do
  @moduledoc """
  Soul (NJ_NEN) starts Nen (`sc_nen`) on the caster at the skill level for
  30/45/60/75/90 s. A player pays 20/30/40/50/60 SP plus 5% of max HP at cast
  end and is refused while HP does not exceed that share; a non-player pays
  nothing. A recast below the held level still pays and leaves the held Nen
  untouched.

  Renewal: 4000 ms cast falling 800 ms per level, plus 1000 ms fixed falling
  200 ms per level. Pre-renewal: 5000 ms cast falling 1000 ms per level.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 543,
    name: :nj_nen,
    shows_own_effect: true,
    requires: [],
    display_name: "Soul",
    max_level: 5,
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :none,
    status: :sc_nen,
    sp_cost: [20, 30, 40, 50, 60],
    hp_cost_rate: List.duplicate(-5, 5),
    cast_time: [
      renewal: [4000, 3200, 2400, 1600, 800],
      pre_renewal: [5000, 4000, 3000, 2000, 1000]
    ],
    fixed_cast_time: [renewal: [1000, 800, 600, 400, 200], pre_renewal: []],
    duration: [30_000, 45_000, 60_000, 75_000, 90_000]

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Caster
  alias Aesir.ZoneServer.Mmo.Skill.Definition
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
    caster_id = adapter.id(caster)
    unit_type = adapter.unit_type(caster)

    params = [
      val1: level,
      caster_id: caster_id,
      source_type: unit_type,
      duration: Definition.table_at_level(definition.duration, level)
    ]

    started = StatusInterpreter.apply_status(unit_type, caster_id, :sc_nen, params)
    Effect.show(caster, :self, level, definition, started)
    {:ok, caster}
  end
end
