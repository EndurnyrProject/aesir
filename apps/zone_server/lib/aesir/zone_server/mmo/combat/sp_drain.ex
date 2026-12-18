defmodule Aesir.ZoneServer.Mmo.Combat.SpDrain do
  @moduledoc "The primary hand's equipment SP drain on a weapon hit."

  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.EquipmentBonuses

  @doc "The signed flat and percentage SP gain against a normal or boss target."
  @spec roll(Combatant.t(), integer()) :: integer()
  def roll(%Combatant{equip_modifiers: mods}, damage) when damage > 0 do
    Map.get(mods, :sp_drain_value, 0) +
      EquipmentBonuses.roll_drain(
        damage,
        Map.get(mods, :sp_drain_rate, 0),
        Map.get(mods, :sp_drain_percent, 0)
      )
  end

  def roll(%Combatant{}, _damage), do: 0

  @doc "Returns the flat SP drain granted against the defender's race."
  @spec race_value(Combatant.t(), Combatant.t()) :: integer()
  defdelegate race_value(attacker, defender), to: EquipmentBonuses, as: :sp_drain_race_value
end
