defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlStun do
  @moduledoc """
  Estun (SL_STUN). Strikes at 100% magic attack plus 5% per level, and stuns a
  medium target at 30% plus 10% per level, for 1.5 s in renewal and 2 s in
  classic before defenses. Level 7 opens Esma Ready. The target rule, the
  endowed element and Kaina's cut are `Skill.EsSpell`'s.

  Range 9, 18 to 30 SP and a 0.5 s delay. Renewal casts in 0.08 s plus 0.02 s
  fixed; classic in 0.1 s.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 468,
    name: :sl_stun,
    requires: [],
    status: :sc_stun,
    display_name: "Estun",
    max_level: 7,
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: :magic,
    element: :endowed,
    range: 9,
    sp_cost: [18, 20, 22, 24, 26, 28, 30],
    duration: [renewal: List.duplicate(1_500, 7), pre_renewal: List.duplicate(2_000, 7)],
    cast_time: [renewal: List.duplicate(80, 7), pre_renewal: List.duplicate(100, 7)],
    fixed_cast_time: [renewal: List.duplicate(20, 7), pre_renewal: []],
    after_cast_delay: List.duplicate(500, 7)

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.EsSpell
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter

  @behaviour Active

  @impl Active
  def dynamic_cost(caster, _target, level, definition),
    do: EsSpell.cost(caster, level, definition)

  @impl Active
  def cast(caster, target, level, definition) do
    EsSpell.cast_and_grant(caster, target, level, definition,
      skill_ratio: 100 + 5 * level,
      additional_effect: &stun(&1, &2, level, definition)
    )
  end

  # A reflected spell reaches its caster, sourced from the reflector.
  defp stun(source, {type, id} = struck, level, definition) do
    with {:ok, %{size: :medium}} <- Combat.resolve_combatant(struck) do
      StatusInterpreter.apply_status(type, id, definition.status,
        val1: level,
        duration: Definition.table_at_level(definition.duration, level),
        success_rate: 30 + 10 * level,
        caster_id: source.unit_id,
        source_type: source.unit_type
      )
    end
  end
end
