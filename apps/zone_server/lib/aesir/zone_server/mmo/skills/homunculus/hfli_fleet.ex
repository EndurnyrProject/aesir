defmodule Aesir.ZoneServer.Mmo.Skills.Homunculus.HfliFleet do
  @moduledoc "Fleeting Move, Filir's ranked ASPD and ATK buff."

  use Aesir.ZoneServer.Mmo.Skill,
    id: 8010,
    name: :hfli_fleet,
    status: :sc_fleet,
    display_name: "Fleeting Move",
    max_level: 5,
    target_type: :self,
    damage_type: :no_damage,
    sp_cost: [30, 40, 50, 60, 70],
    duration: [60_000, 55_000, 50_000, 45_000, 40_000],
    after_cast_delay: [renewal: [], pre_renewal: [60_000, 70_000, 80_000, 90_000, 120_000]],
    after_cast_walk_delay: List.duplicate(1_000, 5),
    cooldown: [
      renewal: [60_000, 75_000, 90_000, 105_000, 120_000],
      pre_renewal: [60_000, 70_000, 80_000, 90_000, 120_000]
    ],
    damage_kind: :none

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter

  @behaviour Active

  @impl Active
  def cast(caster, :self, level, definition) do
    params = [
      val1: level,
      val2: 30 * level,
      val3: 5 + 5 * level,
      caster_id: caster.world_gid,
      source_type: :homunculus,
      duration: Definition.table_at_level(definition.duration, level)
    ]

    started = StatusInterpreter.apply_status(:homunculus, caster.world_gid, :sc_fleet, params)
    Effect.show(caster, :self, level, definition, started)
    {:ok, caster}
  end
end
