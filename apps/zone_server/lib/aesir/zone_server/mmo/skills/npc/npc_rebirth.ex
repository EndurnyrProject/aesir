defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcRebirth do
  @moduledoc "Rebirth lets a monster return once with 20% of maximum HP per level."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 208,
    name: :npc_rebirth,
    display_name: "Rebirth",
    max_level: 1,
    requires: [],
    is_npc: true,
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :magic,
    hit: :normal,
    effect_source: :none,
    status: :sc_rebirth

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Unit.Mob.MobState

  @behaviour Active

  @impl Active
  def cast(%MobState{reborn: false} = caster, target, level, definition) do
    {type, id} = Active.target_unit_ref(caster, target)

    Interpreter.apply_status(type, id, definition.status,
      val1: level,
      duration: :infinite,
      caster_id: caster.instance_id,
      source_type: :mob
    )

    {:ok, caster}
  end

  def cast(caster, _target, _level, _definition), do: {:ok, caster}
end
