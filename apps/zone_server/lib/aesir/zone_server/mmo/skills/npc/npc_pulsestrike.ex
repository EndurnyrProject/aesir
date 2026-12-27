defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcPulsestrike do
  @moduledoc """
  Pulse Strike deals 100% weapon damage per level and pushes enemies seven
  cells away. The classic Bleeding label does not produce a status roll.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 661,
    name: :npc_pulsestrike,
    display_name: "Pulse Strike",
    max_level: 5,
    requires: [],
    is_npc: true,
    target_type: :self,
    effect_source: :none,
    damage_type: :damage,
    damage_kind: :weapon,
    damage_splash: true,
    target_trap: true,
    splash_radius: 7,
    knockback: 7,
    status: [pre_renewal: :sc_bleeding, renewal: nil]

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Active

  @behaviour Active

  @impl Active
  def cast(caster, _target, level, definition), do: blast(caster, level, definition, nil)

  @doc "A caster-centered weapon blast with an optional survival notice per target."
  @spec blast(
          Active.caster(),
          pos_integer(),
          Aesir.ZoneServer.Mmo.Skill.Definition.t(),
          {pid(), module(), term()} | nil
        ) :: {:ok, Active.caster()}
  def blast(caster, level, definition, notice) do
    center = {caster.x, caster.y}

    Combat.execute_splash_attack(caster, center, definition.splash_radius,
      skill_id: definition.id,
      skill_level: level,
      skill_ratio: 100 * level,
      element: definition.element,
      skip_crit: true,
      base_distance: definition.knockback,
      origin: center,
      target_skill_units: true,
      hits_ice_wall: true,
      shoot_range_los: true,
      delivery: {:splash, nil},
      notify_on_survive: notice
    )

    {:ok, caster}
  end
end
