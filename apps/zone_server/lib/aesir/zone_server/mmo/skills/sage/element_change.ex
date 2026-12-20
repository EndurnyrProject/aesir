defmodule Aesir.ZoneServer.Mmo.Skills.Sage.ElementChange do
  @moduledoc """
  Shared behaviour of the four Elemental Change quest skills: the target's
  defence element becomes the skill's element for the status duration. Only
  player casters are restricted to monsters that are not status-immune.

  Renewal and pre-renewal agree on the effect; only the cast type differs per
  skill.
  """
  alias Aesir.ZoneServer.Mmo.Combat.ElementModifiers
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.CastConditions
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @doc """
  Overrides the target's defense element with the skill's own element. At a
  100% rate, the effect shows whether the status started; a player casting on
  anything but an overridable monster shows nothing.
  """
  @spec cast(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()}
  def cast(caster, {:unit, _target} = target, level, definition) do
    {type, id} = target_ref = Active.target_unit_ref(caster, target)

    if allowed_target?(caster, target_ref) do
      params = [
        val1: level,
        val2: ElementModifiers.id(definition.element),
        duration: Definition.table_at_level(definition.duration, level)
      ]

      outcome =
        StatusInterpreter.apply_status(type, id, definition.status, params ++ source(caster))

      Effect.show(caster, {:unit, target_ref}, level, definition, outcome)
    end

    {:ok, caster}
  end

  defp source(%PlayerState{}), do: []

  defp source(caster) do
    {source_type, caster_id} = CastConditions.caster_ref(caster)
    [caster_id: caster_id, source_type: source_type]
  end

  defp allowed_target?(%PlayerState{}, {:mob, id}), do: overridable_mob?(id)
  defp allowed_target?(%PlayerState{}, _target_ref), do: false
  defp allowed_target?(_caster, _target_ref), do: true

  @spec overridable_mob?(integer()) :: boolean()
  defp overridable_mob?(target_id) do
    case UnitRegistry.get_unit(:mob, target_id) do
      {:ok, {MobState, mob_state, _pid}} -> not MobState.status_immune?(mob_state)
      {:error, :not_found} -> false
    end
  end
end
