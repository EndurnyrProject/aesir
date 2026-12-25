defmodule Aesir.ZoneServer.Mmo.StatusEffect.AspdPotion do
  @moduledoc """
  Attack speed given by the four potion tiers.

  Renewal uses the value the item passes (`val1`): flat attack speed on a
  player, a percentage of the attack delay on a Homunculus. Classic ignores it
  and uses the tier: 10, 15, 20 or 25 percent of a player's attack delay, and
  100, 150, 200 or 250 ms off a Homunculus's.

  A unit can hold every tier at once. `ModifierCalculator` counts only the
  highest one held, even when a lower tier is worth more.
  """

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.StatusEffect.Definition
  alias Aesir.ZoneServer.Mmo.StatusEntry

  @doc "The attack speed modifiers of a held potion of `tier`."
  @spec modifiers(0..3, StatusEntry.t(), Definition.context()) :: %{atom() => integer()}
  def modifiers(tier, instance, context) do
    case {GameMode.mode(), context} do
      {:renewal, %{unit_type: :homunculus}} -> %{hom_attack_delay_cut: instance.val1}
      {:renewal, _context} -> %{aspd: instance.val1}
      {:pre_renewal, %{unit_type: :homunculus}} -> %{hom_attack_delay_cut: 50 * (2 + tier)}
      {:pre_renewal, _context} -> %{aspd_rate: 5 * (2 + tier)}
    end
  end
end
