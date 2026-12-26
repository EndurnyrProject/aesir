defmodule Aesir.ZoneServer.Mmo.Skills.Mage.MgFrostdiver do
  @moduledoc """
  Frost Diver (MG_FROSTDIVER). Single-target water magic that can freeze the target.

  A single water hit worth `100 + 10` percent of magic attack per level. On a
  connecting hit it rolls `min(3 * level + 35, level + 60)` percent to freeze the
  target for three seconds per level. Both modes share the damage, the freeze
  chance and the freeze duration. It misses a target immune to magic, which
  thaws if it was frozen.

  Renewal casts it in a flat 0.64 seconds of variable time plus a 0.16 second
  fixed component and locks the caster for half a second.

  Pre-renewal casts it in a flat 0.8 seconds of purely variable time and locks
  the caster for a full 1.5 seconds, which is what makes classic Frost Diver a
  committed opener rather than something to chain.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 15,
    name: :mg_frostdiver,
    requires: [],
    display_name: "Frost Diver",
    max_level: 10,
    duration2: [3000, 6000, 9000, 12_000, 15_000, 18_000, 21_000, 24_000, 27_000, 30_000, 30_000],
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: :magic,
    element: :water,
    range: 9,
    cast_time: [renewal: List.duplicate(640, 10), pre_renewal: List.duplicate(800, 10)],
    fixed_cast_time: List.duplicate(160, 10),
    after_cast_delay: [
      renewal: List.duplicate(500, 10),
      pre_renewal: List.duplicate(1500, 10)
    ],
    sp_cost: [25, 24, 23, 22, 21, 20, 19, 18, 17, 16]

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter

  @behaviour Active

  @impl Active
  def cast(caster, {:unit, target}, level, definition) do
    opts = [
      skill_id: definition.id,
      skill_level: level,
      skill_ratio: 100 + 10 * level,
      element: definition.element,
      skip_range: true,
      immune_miss_ends: :sc_freeze,
      additional_effect: &freeze(&1, &2, level, definition)
    ]

    case Combat.execute_magic_attack(caster, target, opts) do
      {:ok, _hit_ref} -> {:ok, caster}
      {:error, _reason} = error -> error
    end
  end

  # The freeze is the hit's additional effect: it rolls only for a hit that
  # dealt damage to a surviving target, on the caster when the spell was
  # reflected, sourced from the reflector.
  defp freeze(source, {unit_type, unit_id}, level, definition) do
    StatusInterpreter.apply_status(unit_type, unit_id, :sc_freeze,
      duration: Definition.duration2_at_level(definition, level),
      success_rate: freeze_chance(level),
      caster_id: source.unit_id,
      source_type: source.unit_type
    )

    :ok
  end

  @spec freeze_chance(pos_integer()) :: pos_integer()
  defp freeze_chance(level), do: min(3 * level + 35, level + 60)
end
