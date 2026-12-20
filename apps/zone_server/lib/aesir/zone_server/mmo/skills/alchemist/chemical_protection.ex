defmodule Aesir.ZoneServer.Mmo.Skills.Alchemist.ChemicalProtection do
  @moduledoc """
  Shared cast for the four Chemical Protection skills.

  A player casting a coating must target a player wearing the protected piece.
  A target that does not qualify fails the cast and spares the Coating Bottle.
  Other casters skip the equipment check. A refused status start is not a cast
  failure: the effect shows on the target with the start result.

  The weapon piece is whatever the right hand holds. The shield piece is
  whatever the left hand holds: a shield, a left-hand weapon, or a two-handed
  weapon, which fills both hands. Renewal and pre-renewal agree.
  """

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.CastConditions
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @typedoc "The piece a Chemical Protection skill coats."
  @type slot :: :armor | :head_top | :shield | :weapon

  @doc "Applies a coating, checking equipment only when the caster is a player."
  @spec cast(Active.caster(), Active.target(), pos_integer(), Definition.t(), atom(), slot()) ::
          {:ok, Active.caster()} | {:failed, Active.caster(), :invalid_target, :spare_items}
  def cast(caster, target, level, definition, status, slot) do
    {source_type, caster_id} = CastConditions.caster_ref(caster)
    {target_type, target_id} = Active.target_unit_ref(caster, target)

    if source_type != :player or (target_type == :player and slot in worn_slots(target_id)) do
      outcome =
        StatusInterpreter.apply_status(target_type, target_id, status,
          val1: level,
          caster_id: caster_id,
          source_type: source_type,
          duration: Definition.table_at_level(definition.duration, level)
        )

      Effect.show(caster, {:unit, {target_type, target_id}}, level, definition, outcome)
      {:ok, caster}
    else
      {:failed, caster, :invalid_target, :spare_items}
    end
  end

  @doc "A player spares the bottle. Other casters show the refused coating on the cell."
  @spec cast_at_skill_unit(Active.caster(), {:unit, integer()}, pos_integer(), Definition.t()) ::
          {:ok, Active.caster()} | {:failed, PlayerState.t(), :invalid_target, :spare_items}
  def cast_at_skill_unit(%PlayerState{} = caster, _target, _level, _definition),
    do: {:failed, caster, :invalid_target, :spare_items}

  def cast_at_skill_unit(caster, target, level, definition) do
    Effect.show(caster, target, level, definition, {:error, :ineligible_target})
    {:ok, caster}
  end

  @doc """
  The pieces a player target wears that a coating can protect, in the order
  weapon, shield, armor, head top; `[]` for a non-player or a missing unit.
  """
  @spec worn_slots(integer()) :: [slot()]
  def worn_slots(target_id) do
    case UnitRegistry.get_unit(:player, target_id) do
      {:ok, {_module, %PlayerState{stats: %{equipment: equipment}}, _pid}} ->
        Enum.filter([:weapon, :shield, :armor, :head_top], &worn?(equipment, &1))

      _not_a_player ->
        []
    end
  end

  defp worn?(equipment, :weapon), do: equipment.right_hand != nil
  defp worn?(equipment, :shield), do: equipment.left_hand != nil
  defp worn?(equipment, :armor), do: equipment.armor != nil
  defp worn?(equipment, :head_top), do: equipment.head_top != nil
end
