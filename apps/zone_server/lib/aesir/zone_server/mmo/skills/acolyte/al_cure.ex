defmodule Aesir.ZoneServer.Mmo.Skills.Acolyte.AlCure do
  @moduledoc """
  Cure (AL_CURE). Removes Silence, Blind, Confusion, and Bite Scar from an ally.
  A target immune to magic (Hermode, or a player's equipment magic immunity
  that Deadly Defeasance does not lift) keeps them, and the effect shows a
  failure.

  Renewal: single level, fifteen SP, range nine, instant cast with a one-second
  after-cast delay.

  Pre-renewal: identical. Cure has no mode-specific branch: the same cured
  ailments, cost, range and timing in both modes.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 35,
    name: :al_cure,
    requires: [],
    display_name: "Cure",
    max_level: 1,
    duration2: [6000],
    target_type: :target_ally,
    damage_kind: :magic,
    range: 9,
    sp_cost: [15],
    after_cast_delay: [1_000]

  alias Aesir.ZoneServer.Mmo.Combat.MagicDefense
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage

  @behaviour Active

  @impl Active
  defdelegate cast_at_skill_unit(caster, target, level, definition), to: Effect, as: :show_on_cell

  @statuses_to_remove [:sc_silence, :sc_blind, :sc_confusion, :sc_bitescar]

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
  @spec cast(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()} | {:error, atom()}
  def cast(caster, target, level, definition) do
    {unit_type, target_id} = ref = target_ref(caster, target)

    if immune?(ref) do
      Effect.show(caster, target, level, definition, {:error, :immune})
    else
      Enum.each(@statuses_to_remove, fn status ->
        StatusInterpreter.remove_status(unit_type, target_id, status)
      end)

      Effect.show(caster, target, level, definition)
    end

    {:ok, caster}
  end

  defp immune?({unit_type, unit_id} = ref) do
    StatusStorage.has_status?(unit_type, unit_id, :sc_hermode) or
      (not StatusStorage.has_status?(unit_type, unit_id, :sc_deadly_defeasance) and
         MagicDefense.immune?(ref))
  end

  defp target_ref(caster, target), do: Active.target_unit_ref(caster, target)
end
