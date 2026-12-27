defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcDefender do
  @moduledoc """
  Monster Defender grants Armor for fifteen seconds at every cast level in
  both modes. Normally self-targeted, it honors the monster's selected target.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 205,
    name: :npc_defender,
    requires: [],
    status: :sc_armor,
    display_name: "Defender",
    max_level: 1,
    target_type: :self,
    damage_type: :no_damage,
    is_npc: true,
    damage_kind: :none,
    hit: :normal,
    duration: [15_000]

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter

  @behaviour Active

  @impl Active
  def cast(caster, target, level, definition) do
    {source_type, source_id} = Active.target_unit_ref(caster, :self)
    {target_type, target_id} = Active.target_unit_ref(caster, target)

    started =
      Interpreter.apply_status(target_type, target_id, :sc_armor,
        val1: level,
        duration: Definition.table_at_level(definition.duration, level),
        caster_id: source_id,
        source_id: source_id,
        source_type: source_type
      )

    Effect.show(caster, target, level, definition, started)
    {:ok, caster}
  end
end
