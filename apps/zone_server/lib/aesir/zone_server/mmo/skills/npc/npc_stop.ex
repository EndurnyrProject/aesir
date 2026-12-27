defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcStop do
  @moduledoc """
  Stop immobilizes the target for 15 seconds. Only a successful lock also
  immobilizes the caster. Ending either lock releases its matching peer.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 342,
    name: :npc_stop,
    display_name: "Stop",
    max_level: 1,
    requires: [],
    is_npc: true,
    target_type: :target_enemy,
    damage_type: :no_damage,
    damage_kind: :none,
    range: -2,
    duration: [15_000],
    status: :sc_stop

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter

  @behaviour Active

  @impl Active
  def cast(caster, target, level, definition) do
    {source_type, source_id} = source = Active.target_unit_ref(caster, :self)
    victim = Active.target_unit_ref(caster, target)

    opts = [
      val1: level,
      caster_id: source_id,
      source_type: source_type,
      duration: Definition.table_at_level(definition.duration, level)
    ]

    result = lock(victim, source, opts)
    Effect.show(caster, target, level, definition, result)
    if result == :ok, do: lock(source, victim, opts)
    {:ok, caster}
  end

  defp lock({type, id}, {_, peer_id} = peer, opts) do
    Interpreter.apply_status(type, id, :sc_stop, [val2: peer_id, state: %{peer: peer}] ++ opts)
  end
end
