defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjKamaitachi do
  @moduledoc """
  Kamaitachi (NJ_KAMAITACHI) cuts a wind lane toward its target, consuming a
  Wind Stone.

  The lane runs `level + 4` cells from the caster's own cell in one of eight
  directions toward the target, three cells wide, and strikes every living enemy
  on it with a line from the caster clear of walls, each for `100 + 100 * level`
  percent wind magic. A monster's lane also strikes enemy traps and Ice Wall. When
  the lane dealt no damage (no enemy on it, or every strike dealt nothing) the
  target takes one more direct strike, even if the lane already struck it; a
  reflected strike counts as damage.

  A target that is gone or on another map when the cast ends costs nothing. A
  dead player target costs the SP and keeps the stone. A target still standing
  when the skill strikes but fully immune to magic shows a miss, costs the SP
  and keeps the stone; so does one that died or left in that instant.

  Renewal splits each strike into five equal divisions, flooring the total, and
  casts in 1.2 seconds of variable time plus 0.3 fixed. Pre-renewal deals each
  strike whole and casts in 4 seconds of variable time.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 542,
    name: :nj_kamaitachi,
    shows_own_effect: true,
    hit: :multi_hit,
    display_name: "Kamaitachi",
    max_level: 5,
    requires: [],
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: :magic,
    element: :wind,
    range: [5, 6, 7, 8, 9],
    splash_radius: 1,
    hit_count: [renewal: -5, pre_renewal: 1],
    target_trap: true,
    cast_time: [renewal: List.duplicate(1200, 5), pre_renewal: List.duplicate(4000, 5)],
    fixed_cast_time: [renewal: List.duplicate(300, 5), pre_renewal: []],
    sp_cost: [24, 28, 32, 36, 40],
    item_cost: [%{id: 7523, amount: 1}]

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.MagicAttack
  alias Aesir.ZoneServer.Mmo.Combat.MagicDefense
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition

  @behaviour Active

  @impl Active
  def cast(caster, {:unit, target}, level, definition) do
    attacker = caster.__struct__.to_combatant(caster)

    case primary(attacker, target) do
      {:ok, _primary} ->
        strike(caster, target, level, definition)

      {:immune, primary} ->
        MagicAttack.broadcast_magic_miss(attacker, primary, definition.id, level)
        {:ok, caster, :no_consume}

      :unreachable ->
        {:ok, caster, :no_consume}
    end
  end

  defp primary(%{map_name: map_name}, target) do
    with {:ok, _type, {_x, _y, ^map_name}} <- TargetResolver.resolve_target_position(target),
         {:ok, _pid, state, type} <- TargetResolver.resolve(target),
         :ok <- TargetResolver.ensure_targetable(state, type) do
      primary = state.__struct__.to_combatant(state)
      if MagicDefense.full_immunity?(primary), do: {:immune, primary}, else: {:ok, primary}
    else
      _gone_or_dead -> :unreachable
    end
  end

  defp strike(caster, target, level, definition) do
    opts = [
      skill_id: definition.id,
      skill_level: level,
      skill_ratio: 100 + 100 * level,
      element: definition.element,
      hit_divisions: Definition.hit_count_at_level(definition, level)
    ]

    lane = [length: level + 4, width: 1, target_skill_units: true, hits_ice_wall: true]

    case Combat.execute_magic_line_attack(caster, target, opts ++ lane) do
      [] ->
        Combat.execute_magic_attack(caster, target, [skip_range: true] ++ opts)
        {:ok, caster}

      [_ | _] ->
        {:ok, caster}

      {:error, _left_or_gone} ->
        {:ok, caster, :no_consume}
    end
  end
end
