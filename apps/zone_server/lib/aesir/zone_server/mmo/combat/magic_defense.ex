defmodule Aesir.ZoneServer.Mmo.Combat.MagicDefense do
  @moduledoc """
  Resolves equipment-based magic reflection and equipment/status-based magic
  reduction and immunity in renewal and pre-renewal. A monster or Homunculus has
  no reduction but Wand of Hermode's, which is complete.
  """

  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @status_immunity_threshold 50
  @typedoc "The result of resolving an incoming magic hit."
  @type outcome :: :hit | :miss | :reflect

  @doc """
  Decides a from-caster magic hit once it has settled on its target and before
  any packet is built. `hit_info.damage` is what the target's reductions, damage
  statuses and siege rate left: a hit left with nothing cannot be reflected and
  never rolls.
  """
  @spec resolve(Combatant.t(), map()) :: outcome()
  def resolve(%Combatant{} = defender, hit_info) do
    resolve(defender, hit_info, &Resistance.roll_success/1)
  end

  @doc "Decides a from-caster magic hit using an injectable reflection roll."
  @spec resolve(Combatant.t(), map(), (non_neg_integer() -> boolean())) :: outcome()
  def resolve(%Combatant{} = defender, hit_info, roll) do
    cond do
      Map.get(hit_info, :reflected, false) -> :hit
      full_immunity?(defender) -> :miss
      not Map.get(hit_info, :from_caster?, false) -> :hit
      Map.get(hit_info, :damage, 1) <= 0 -> :hit
      roll.(Map.get(defender.equip_modifiers, :magic_damage_return, 0)) -> :reflect
      true -> :hit
    end
  end

  @doc "Applies the target's magic reduction to incoming damage."
  @spec reduce(integer(), Unit.unit_type(), integer()) :: integer()
  def reduce(damage, :player, target_id) do
    case UnitRegistry.get_unit_info(:player, target_id) do
      {:ok, %{magic_reduction: reduction}} ->
        damage - div(damage * reduction, 100)

      _missing_or_non_equipped ->
        damage
    end
  end

  def reduce(damage, target_type, target_id),
    do: if(hermode?(target_type, target_id), do: 0, else: damage)

  @doc "Returns whether a unit has enough magic reduction to refuse magic-applied effects."
  @spec immune?(Ref.t()) :: boolean()
  def immune?({:player, target_id}) do
    case UnitRegistry.get_unit_info(:player, target_id) do
      {:ok, %{magic_reduction: reduction}} ->
        reduction >= @status_immunity_threshold

      _missing_or_non_equipped ->
        false
    end
  end

  def immune?({unit_type, unit_id}), do: hermode?(unit_type, unit_id)

  @doc "Returns whether a combatant has complete magic immunity after clamping."
  @spec full_immunity?(Combatant.t()) :: boolean()
  def full_immunity?(%Combatant{unit_type: :player} = combatant),
    do: combatant.magic_reduction == 100

  def full_immunity?(%Combatant{unit_type: type, unit_id: id}), do: hermode?(type, id)

  defp hermode?(unit_type, unit_id),
    do: StatusStorage.has_status?(unit_type, unit_id, :sc_hermode)
end
