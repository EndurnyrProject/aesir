defmodule Aesir.ZoneServer.Mmo.Skills.Alchemist.ChemicalProtection do
  @moduledoc """
  Shared cast for the four Chemical Protection skills.

  The reference skill implementation refuses a target that is not a player or
  is missing the protected piece. The failure is reported, and skipping cast-end
  requirement consumption spares the Coating Bottle. A refused status start is
  not a cast failure: the effect shows on the target with the start result.

  The weapon piece is whatever the right hand holds. The shield piece is
  whatever the left hand holds: a shield, a left-hand weapon, or a two-handed
  weapon, which fills both hands. Renewal and pre-renewal agree.
  """

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @typedoc "The piece a Chemical Protection skill coats."
  @type slot :: :armor | :head_top | :shield | :weapon

  @doc "Applies `status` to a player target wearing `slot`, sparing the bottle otherwise."
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t(), atom(), slot()) ::
          {:ok, PlayerState.t()} | {:failed, PlayerState.t(), atom(), :spare_items}
  def cast(
        %PlayerState{character_id: caster_id} = caster,
        target,
        level,
        definition,
        status,
        slot
      ) do
    with {:player, target_id} <- Active.target_unit_ref(caster, target),
         true <- slot in worn_slots(target_id) do
      outcome =
        StatusInterpreter.apply_status(:player, target_id, status,
          val1: level,
          caster_id: caster_id,
          duration: Definition.table_at_level(definition.duration, level)
        )

      Effect.show(caster, target, level, definition, outcome)
      {:ok, caster}
    else
      _not_coatable -> {:failed, caster, :invalid_target, :spare_items}
    end
  end

  @doc """
  A coating aimed at a skill unit, which is not a player: the refusal is
  reported and the bottle is spared.
  """
  @spec cast_at_skill_unit(PlayerState.t()) ::
          {:failed, PlayerState.t(), :invalid_target, :spare_items}
  def cast_at_skill_unit(caster), do: {:failed, caster, :invalid_target, :spare_items}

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
