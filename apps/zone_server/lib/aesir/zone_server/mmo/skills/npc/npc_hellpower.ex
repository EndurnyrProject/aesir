defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcHellpower do
  @moduledoc "Hell Power has a 20% chance per level to bar resurrection and new Devotion links."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 683,
    name: :npc_hellpower,
    display_name: "Hell Power",
    max_level: 5,
    requires: [],
    is_npc: true,
    target_type: :target_enemy,
    damage_type: :no_damage,
    damage_kind: :none,
    range: -7,
    hit: :normal,
    duration2: [180_000],
    status: :sc_hellpower

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter

  @behaviour Active

  @impl Active
  def cast(caster, target, level, definition) do
    {type, id} = Active.target_unit_ref(caster, target)
    {source_type, source_id} = Active.target_unit_ref(caster, :self)

    outcome =
      Interpreter.apply_status(type, id, definition.status,
        val1: level,
        caster_id: source_id,
        source_type: source_type,
        success_rate: 20 * level,
        duration: Definition.duration2_at_level(definition, level)
      )

    Effect.show(caster, target, level, definition, outcome)
    {:ok, caster}
  end
end
