defmodule Aesir.ZoneServer.Mmo.Combat.TargetedPenalty do
  @moduledoc """
  The DEF and FLEE a player loses while three or more units target it.

  The attacker count is the target's standing-attack counter
  (`UnitRegistry.target_count/1`). Only player targets are penalised.

  - FLEE: each attacker from the third on takes 10 percent, and a penalised
    FLEE never drops below 1.
  - DEF: each attacker from the third on takes 5 percent of the hard DEF and
    the soft DEF, counting at most 22 attackers. Steel Body keeps the hard DEF.
    The soft DEF never drops below 1, penalised or not.
  """

  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @first_penalised 3
  @flee_step 10
  @def_step 5
  @max_def_attackers div(100, @def_step) + @first_penalised - 1

  @doc "The defender's FLEE for an accuracy roll."
  @spec flee(Combatant.t()) :: integer()
  def flee(%Combatant{unit_type: :player} = defender) do
    flee = defender.combat_stats.flee

    case penalised_attackers(defender) do
      0 -> flee
      count -> max(div(flee * (100 - count * @flee_step), 100), 1)
    end
  end

  def flee(%Combatant{} = defender), do: defender.combat_stats.flee

  @doc """
  Applies the DEF penalty to a hit's `{hard, soft}` defense, after the
  attacker's equipment DEF-ignore and before the VIT roll.
  """
  @spec defense(Combatant.t(), {integer(), integer()}) :: {integer(), integer()}
  def defense(%Combatant{unit_type: :player} = defender, {hard, soft}) do
    {hard, soft} =
      case min(penalised_attackers(defender), @max_def_attackers - @first_penalised + 1) do
        0 ->
          {hard, soft}

        count ->
          rate = 100 - count * @def_step

          hard =
            if StatusStorage.has_status?(:player, defender.unit_id, :sc_steelbody),
              do: hard,
              else: div(hard * rate, 100)

          {hard, div(soft * rate, 100)}
      end

    {hard, max(soft, 1)}
  end

  def defense(%Combatant{}, defense), do: defense

  # Attackers past the second; 0 below the threshold.
  defp penalised_attackers(defender) do
    max(UnitRegistry.target_count({:player, defender.unit_id}) - @first_penalised + 1, 0)
  end
end
