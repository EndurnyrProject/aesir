defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcPowerup do
  @moduledoc """
  Power Up raises the caster's attack rate by 200% and doubles HIT in both
  modes. Only the duration scales with level, at five seconds per level.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 349,
    name: :npc_powerup,
    requires: [],
    status: :sc_powerup,
    display_name: "Power Up",
    max_level: 5,
    target_type: :self,
    damage_type: :no_damage,
    is_npc: true,
    damage_kind: :none,
    duration: Enum.map(1..5, &(&1 * 5_000))

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter

  @behaviour Active

  @impl Active
  def cast(caster, _target, level, definition) do
    {unit_type, caster_id} = Active.target_unit_ref(caster, :self)

    started =
      Interpreter.apply_status(unit_type, caster_id, :sc_powerup,
        val1: 200,
        val2: 100,
        duration: Definition.table_at_level(definition.duration, level),
        caster_id: caster_id,
        source_id: caster_id,
        source_type: unit_type
      )

    Effect.show(caster, :self, level, definition, started)
    {:ok, caster}
  end
end
