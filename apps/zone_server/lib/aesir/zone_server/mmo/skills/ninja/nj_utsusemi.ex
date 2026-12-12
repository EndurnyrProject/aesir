defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjUtsusemi do
  @moduledoc """
  Cicada Skin Shedding (NJ_UTSUSEMI) starts Cicada Skin Sheeding
  (`sc_utsusemi`) on the caster at the skill level for 20/30/40/50/60 s, for
  12/15/18/21/24 SP and a 1000 ms after-cast delay, identical in renewal and
  pre-renewal. A recast below the held level leaves the held status untouched;
  any other recast refills its charges and restarts its duration.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 531,
    name: :nj_utsusemi,
    shows_own_effect: true,
    requires: [],
    display_name: "Cicada Skin Sheeding",
    max_level: 5,
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :none,
    status: :sc_utsusemi,
    knockback: 7,
    sp_cost: [12, 15, 18, 21, 24],
    after_cast_delay: List.duplicate(1_000, 5),
    duration: [20_000, 30_000, 40_000, 50_000, 60_000]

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

    started = StatusInterpreter.apply_status(unit_type, caster_id, :sc_utsusemi, params)
    Effect.show(caster, :self, level, definition, started)
    {:ok, caster}
  end
end
