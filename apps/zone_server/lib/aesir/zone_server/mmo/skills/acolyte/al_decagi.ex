defmodule Aesir.ZoneServer.Mmo.Skills.Acolyte.AlDecagi do
  @moduledoc """
  Decrease AGI (AL_DECAGI). Single-target enemy debuff that lands on a roll of
  `50 + 3 * level + (caster base level + caster INT) / 5` percent and, on
  success, applies SC_DECREASEAGI: AGI down by `2 + level` plus a flat movement
  slow, for forty seconds at level 1 growing by ten seconds per level. SP is
  consumed whether the roll lands or not (the cast interpreter deducts it after
  `cast/4` returns).

  Renewal: a three-quarter-second variable cast plus a fixed quarter second, and
  a one-second after-cast delay.

  Pre-renewal: a flat one-second cast with no fixed component, and the same
  one-second after-cast delay. The landing roll, the debuff magnitude and the
  durations are identical in both modes.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    shows_own_effect: true,
    id: 30,
    name: :al_decagi,
    requires: [],
    display_name: "Decrease AGI",
    max_level: 10,
    target_type: :target_enemy,
    damage_type: :no_damage,
    damage_kind: :magic,
    range: 9,
    sp_cost: [15, 17, 19, 21, 23, 25, 27, 29, 31, 33],
    cast_time: [renewal: List.duplicate(750, 10), pre_renewal: List.duplicate(1_000, 10)],
    fixed_cast_time: [renewal: List.duplicate(250, 10), pre_renewal: []],
    after_cast_delay: List.duplicate(1_000, 10),
    duration: [
      40_000,
      50_000,
      60_000,
      70_000,
      80_000,
      90_000,
      100_000,
      110_000,
      120_000,
      130_000
    ]

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @behaviour Active

  @impl Active
  def cast(caster, {:unit, target}, level, definition) do
    %{base_level: base_level, int: caster_int} = caster_stats(caster)
    {source_type, source_id} = source_ref(caster)
    rate = 50 + 3 * level + div(base_level + caster_int, 5)

    {unit_type, unit_id} = target_ref(target)
    duration = Definition.table_at_level(definition.duration, level)

    outcome =
      StatusInterpreter.apply_status(unit_type, unit_id, :sc_decreaseagi,
        val1: level,
        caster_id: source_id,
        source_type: source_type,
        duration: duration,
        success_rate: rate
      )

    Effect.show(caster, {:unit, target}, level, definition, outcome)
    {:ok, caster}
  end

  defp caster_stats(%{character_id: _} = caster), do: PlayerState.get_stats(caster)

  defp caster_stats(caster) do
    combatant = caster.__struct__.to_combatant(caster)
    %{base_level: combatant.progression.base_level, int: combatant.base_stats.int}
  end

  defp source_ref(%{character_id: unit_id}), do: {:player, unit_id}
  defp source_ref(%{instance_id: unit_id}), do: {:mob, unit_id}

  defp target_ref({unit_type, unit_id}), do: {unit_type, unit_id}

  defp target_ref(target_id) do
    if UnitRegistry.unit_exists?(:mob, target_id),
      do: {:mob, target_id},
      else: {:player, target_id}
  end
end
