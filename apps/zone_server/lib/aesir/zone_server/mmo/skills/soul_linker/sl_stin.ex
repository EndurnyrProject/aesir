defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlStin do
  @moduledoc """
  Estin (SL_STIN). Strikes a small target at 100% magic attack plus 10% per
  level, and any other at 1%, and pushes it two cells. Level 7 opens Esma Ready.
  The target rule, the endowed element and Kaina's cut are `Skill.EsSpell`'s.

  Range 9, 18 to 30 SP and a 0.5 s delay. Renewal casts in 0.08 s plus 0.02 s
  fixed; classic in 0.1 s.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 467,
    name: :sl_stin,
    requires: [],
    display_name: "Estin",
    max_level: 7,
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: :magic,
    element: :endowed,
    range: 9,
    knockback: 2,
    sp_cost: [18, 20, 22, 24, 26, 28, 30],
    cast_time: [renewal: List.duplicate(80, 7), pre_renewal: List.duplicate(100, 7)],
    fixed_cast_time: [renewal: List.duplicate(20, 7), pre_renewal: []],
    after_cast_delay: List.duplicate(500, 7)

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.EsSpell

  @behaviour Active

  @impl Active
  def dynamic_cost(caster, _target, level, definition),
    do: EsSpell.cost(caster, level, definition)

  @impl Active
  def cast(caster, target, level, definition) do
    EsSpell.cast_and_grant(caster, target, level, definition,
      skill_ratio: skill_ratio(Active.target_unit_ref(caster, target), level)
    )
  end

  defp skill_ratio(target_ref, level) do
    case Combat.resolve_combatant(target_ref) do
      {:ok, %{size: :small}} -> 100 + 10 * level
      _larger_or_gone -> 1
    end
  end
end
