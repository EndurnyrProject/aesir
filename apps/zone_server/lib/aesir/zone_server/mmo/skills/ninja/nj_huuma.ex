defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjHuuma do
  @moduledoc """
  Throw Huuma Shuriken strikes every enemy, enemy trap and Ice Wall around its
  target that the target can see, with weapon-element damage split into its
  negative hit count. It needs an equipped Huuma Shuriken and throws no ammo.

  Renewal strikes for `100 + (-150 + 250 * level)` percent over a radius of 1
  (2 from level 4), first showing the caster's throw on its target with no
  damage number. Pre-renewal strikes for `150 + 150 * level` percent over a
  radius of 1 and first divides each target's base damage by the enemy
  characters counted around the target, walls ignored, at least one. Each hit
  shows as a multi-hit.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 525,
    name: :nj_huuma,
    shows_own_effect: true,
    hit: :multi_hit,
    display_name: "Throw Huuma Shuriken",
    max_level: 5,
    requires: [],
    target_type: :target_enemy,
    target_trap: true,
    damage_type: :damage,
    damage_kind: :weapon,
    range: 9,
    element: :weapon,
    hit_count: [-3, -3, -4, -4, -5],
    splash_radius: [renewal: [1, 1, 1, 2, 2], pre_renewal: [1, 1, 1, 1, 1]],
    damage_splash: true,
    require_weapon: [:huuma],
    sp_cost: [renewal: [15, 20, 25, 30, 35], pre_renewal: [20, 25, 30, 35, 40]],
    cast_time: [renewal: List.duplicate(1_000, 5), pre_renewal: List.duplicate(3_000, 5)],
    fixed_cast_time: [renewal: List.duplicate(500, 5), pre_renewal: []],
    after_cast_delay: [renewal: List.duplicate(500, 5), pre_renewal: List.duplicate(2_000, 5)]

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.PacketFactory
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Unit.Mob.MobState

  @behaviour Active

  @impl Active
  def cast(caster, {:unit, target}, level, definition) do
    with :ok <- strike(caster, target, level, definition), do: {:ok, caster}
  end

  @impl Active
  def mob_cast(%MobState{} = caster, {:unit, type, id}, level, definition, _row),
    do: strike(caster, {type, id}, level, definition)

  defp strike(caster, target, level, definition) do
    with {:ok, %{position: center} = primary} <- Combat.resolve_combatant(target) do
      mode = GameMode.mode()
      show_throw(mode, caster, primary, level, definition)

      _ =
        Combat.execute_splash_attack(
          caster,
          center,
          Definition.splash_radius_at_level(definition, level),
          skill_id: definition.id,
          skill_level: level,
          skill_ratio: ratio(mode, level),
          hit_divisions: Definition.hit_count_at_level(definition, level),
          skip_crit: true,
          target_skill_units: true,
          hits_ice_wall: true,
          shoot_range_los: true,
          split: mode == :pre_renewal,
          delivery: {:splash, {primary.unit_type, primary.unit_id}},
          display_type: display_type(mode)
        )

      :ok
    end
  end

  defp show_throw(:renewal, caster, primary, level, definition) do
    attacker = caster.__struct__.to_combatant(caster)
    packet = PacketFactory.build_skill_motion_packet(attacker, primary, definition.id, level)
    DamageApplication.broadcast_nearby(primary, packet)
  end

  defp show_throw(:pre_renewal, _caster, _primary, _level, _definition), do: :ok

  # Pre-renewal shows every recipient as a multi-hit at the cast level; renewal
  # shows the skill's own display.
  defp display_type(:renewal), do: nil
  defp display_type(:pre_renewal), do: :multi_hit

  defp ratio(:renewal, level), do: 100 + (-150 + 250 * level)
  defp ratio(:pre_renewal, level), do: 150 + 150 * level
end
