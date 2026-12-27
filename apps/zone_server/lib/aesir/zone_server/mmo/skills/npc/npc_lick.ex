defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcLick do
  @moduledoc """
  Lick drains 100 SP before attempting Stun at 20% per level. Before resistance
  the stun lasts 4.5 seconds in renewal and 5 seconds in pre-renewal.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 206,
    name: :npc_lick,
    display_name: "Lick",
    max_level: 5,
    requires: [],
    is_npc: true,
    target_type: :target_enemy,
    damage_type: :no_damage,
    damage_kind: :weapon,
    range: 1,
    element: :weapon,
    duration2: [renewal: [4_500], pre_renewal: [5_000]],
    status: :sc_stun

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Unit.Resource

  @behaviour Active

  @impl Active
  def cast(caster, target, level, definition) do
    {type, id} = ref = Active.target_unit_ref(caster, target)
    {source_type, source_id} = Active.target_unit_ref(caster, :self)
    Resource.drain_sp(ref, 100)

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
