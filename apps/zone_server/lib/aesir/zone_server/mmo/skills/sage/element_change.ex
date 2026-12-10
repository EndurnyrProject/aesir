defmodule Aesir.ZoneServer.Mmo.Skills.Sage.ElementChange do
  @moduledoc """
  Shared behaviour of the four Elemental Change quest skills: the target monster's
  defence element becomes the skill's element for the status duration. A
  status-immune monster (boss, guardian, battlefield) is left as it is.

  Renewal and pre-renewal agree on the effect; only the cast type differs per
  skill.
  """
  alias Aesir.ZoneServer.Mmo.Combat.ElementModifiers
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @doc """
  Overrides the target monster's defense element with the skill's own element.

  As in the reference, the status is applied to the target at a 100% rate.
  `val1` is the element level, taken from the skill level, and `val2` is the
  source element id, taken from the skill's element. The caster is not carried
  because `sc_elementalchange` reads no caster context.
  """
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()}
  def cast(caster, {:unit, target_id}, level, definition) do
    if overridable_mob?(target_id) do
      StatusInterpreter.apply_status(:mob, target_id, definition.status,
        val1: level,
        val2: ElementModifiers.id(definition.element),
        duration: Definition.table_at_level(definition.duration, level)
      )
    end

    {:ok, caster}
  end

  @spec overridable_mob?(integer()) :: boolean()
  defp overridable_mob?(target_id) do
    case UnitRegistry.get_unit(:mob, target_id) do
      {:ok, {MobState, mob_state, _pid}} -> not MobState.status_immune?(mob_state)
      {:error, :not_found} -> false
    end
  end
end
