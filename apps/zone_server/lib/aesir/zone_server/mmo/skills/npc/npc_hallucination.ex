defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcHallucination do
  @moduledoc """
  Hallucination has a 20% chance per level to distort the target's displayed
  damage for 30 seconds without changing the damage dealt.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 207,
    name: :npc_hallucination,
    display_name: "Hallucination",
    max_level: 5,
    requires: [],
    is_npc: true,
    target_type: :target_enemy,
    damage_type: :no_damage,
    damage_kind: :magic,
    range: 9,
    hit: :normal,
    duration2: [30_000],
    status: :sc_hallucination

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter

  @behaviour Active

  @impl Active
  def cast(caster, target, level, definition) do
    {type, id} = Active.target_unit_ref(caster, target)
    {source_type, source_id} = Active.target_unit_ref(caster, :self)

    result =
      Interpreter.apply_status(type, id, definition.status,
        val1: level,
        caster_id: source_id,
        source_type: source_type,
        success_rate: 20 * level,
        duration: Definition.duration2_at_level(definition, level)
      )

    Effect.show(caster, target, level, definition, result)
    {:ok, caster}
  end
end
