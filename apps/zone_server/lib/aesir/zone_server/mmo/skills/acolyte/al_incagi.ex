defmodule Aesir.ZoneServer.Mmo.Skills.Acolyte.AlIncagi do
  @moduledoc """
  Increase AGI (AL_INCAGI). Grants an ally the SC_INCREASEAGI buff: AGI up by
  `2 + level`, attack speed up by the skill level, and a flat movement haste.
  The buff lasts a minute at level 1 and grows by twenty seconds per level.
  A player transformed by Undead Attribute Change takes one damage instead
  of the buff, unless already at one HP.

  The skill costs the caster HP as well as SP: a flat fifteen HP at every level
  in both modes.

  Renewal: an eight-tenths-of-a-second variable cast plus a fixed two-tenths of
  a second, and a four-tenths-of-a-second after-cast delay.

  Pre-renewal: a flat one-second cast with no fixed component (pre-renewal has no
  fixed-cast concept at all) and a full second of after-cast delay. Buff
  magnitudes and durations are the same in both modes.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 29,
    name: :al_incagi,
    requires: [],
    status: :sc_increaseagi,
    display_name: "Increase AGI",
    max_level: 10,
    target_type: :target_ally,
    damage_kind: :magic,
    range: 9,
    sp_cost: [18, 21, 24, 27, 30, 33, 36, 39, 42, 45],
    hp_cost: List.duplicate(15, 10),
    cast_time: [renewal: List.duplicate(800, 10), pre_renewal: List.duplicate(1_000, 10)],
    fixed_cast_time: [renewal: List.duplicate(200, 10), pre_renewal: []],
    after_cast_delay: [renewal: List.duplicate(400, 10), pre_renewal: List.duplicate(1_000, 10)],
    duration: [
      60_000,
      80_000,
      100_000,
      120_000,
      140_000,
      160_000,
      180_000,
      200_000,
      220_000,
      240_000
    ]

  alias Aesir.ZoneServer.Mmo.Combat.SkillAttack
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter

  @behaviour Active

  @impl Active
  defdelegate cast_at_skill_unit(caster, target, level, definition), to: Effect, as: :show_on_cell

  @doc """
  A player's use on a Homunculus other than their own is refused silently
  before anything else is checked.
  """
  @impl Active
  @spec skilluse_check(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          :ok | {:error, :target_restricted}
  def skilluse_check(caster, target, level, definition),
    do: validate(caster, target, level, definition)

  @impl Active
  def validate(%{character_id: caster_id}, {:unit, {:homunculus, gid}}, _level, _definition) do
    with {:ok, caster_combatant} <- TargetResolver.resolve_combatant(:player, caster_id),
         {:ok, target_combatant} <- TargetResolver.resolve_combatant(:homunculus, gid),
         true <- Targeting.direct_support?(caster_combatant, target_combatant) do
      :ok
    else
      _ -> {:error, :target_restricted}
    end
  end

  def validate(_caster, {:unit, {:homunculus, _gid}}, _level, _definition),
    do: {:error, :target_restricted}

  def validate(_caster, _target, _level, _definition), do: :ok

  @impl Active
  def cast(caster, target, level, definition) do
    caster_id = Active.caster_unit_id(caster)
    {unit_type, target_id} = target_ref(caster, target)
    duration = Definition.table_at_level(definition.duration, level)

    params = [val1: level, val2: 2 + level, caster_id: caster_id, duration: duration]

    Effect.show(caster, target, level, definition)

    if SkillAttack.undead_support(caster, {unit_type, target_id}, level, definition) == :normal do
      StatusInterpreter.apply_status(unit_type, target_id, :sc_increaseagi, params)
    end

    {:ok, caster}
  end

  defp target_ref(caster, target), do: Active.target_unit_ref(caster, target)
end
