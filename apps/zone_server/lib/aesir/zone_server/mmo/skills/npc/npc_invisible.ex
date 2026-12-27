defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcInvisible do
  @moduledoc """
  Invisible starts Cloaking without breaking it on swings or skill use. Monsters
  cloak for ten seconds at full speed. Players instead spend SP every 30 seconds.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 353,
    name: :npc_invisible,
    display_name: "Invisible",
    max_level: 1,
    requires: [],
    is_npc: true,
    target_type: :passive,
    damage_type: :no_damage,
    damage_kind: :none,
    hit: :normal,
    duration: [30_000],
    status: :sc_cloaking

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter

  @behaviour Active

  @impl Active
  def cast(caster, target, level, definition) do
    {type, id} = Active.target_unit_ref(caster, target)
    {source_type, source_id} = Active.target_unit_ref(caster, :self)
    interval = Definition.table_at_level(definition.duration, level)

    params =
      if type == :mob,
        do: [val1: 10, duration: 10_000],
        else: [val1: level, val2: interval, tick: interval, duration: :infinite]

    result =
      Interpreter.apply_status(
        type,
        id,
        definition.status,
        [caster_id: source_id, source_type: source_type, val4: 6] ++ params
      )

    Effect.show(caster, target, level, definition, result)
    {:ok, caster}
  end
end
