defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcMagicalattack do
  @moduledoc """
  Demon Shock Attack strikes for 100% MATK in the caster's weapon element.
  For 15 seconds ordinary swings repeat the strike without extending the timer.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 192,
    name: :npc_magicalattack,
    display_name: "Demon Shock Attack",
    max_level: 1,
    requires: [],
    is_npc: true,
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: :magic,
    range: -7,
    element: :weapon,
    duration: [15_000],
    status: :sc_magicalattack

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter

  @behaviour Active

  @impl Active
  def cast(caster, {:unit, target}, level, definition) do
    with {:ok, _hit} <- Combat.execute_magic_attack(caster, target, attack_options(level)) do
      {type, id} = Active.target_unit_ref(caster, :self)

      Interpreter.apply_status(type, id, definition.status,
        val1: level,
        caster_id: id,
        source_type: type,
        duration: Definition.table_at_level(definition.duration, level)
      )

      {:ok, caster}
    end
  end

  @doc "The same magic hit is used for the initial cast and each replacement swing."
  @spec attack_options(pos_integer()) :: keyword()
  def attack_options(level) do
    [skill_id: 192, skill_level: level, skill_ratio: 100, element: :weapon, skip_range: true]
  end
end
