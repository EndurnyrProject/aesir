defmodule Aesir.ZoneServer.Mmo.Combat.HpDrain do
  @moduledoc "The primary hand's equipment HP drain roll on a weapon hit."

  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.EquipmentBonuses

  @doc "The signed HP gained from the primary hand's percentage bonus."
  @spec roll(Combatant.t(), integer()) :: integer()
  def roll(%Combatant{} = attacker, damage) do
    EquipmentBonuses.roll_drain(
      damage,
      EquipmentBonuses.hp_drain_rate(attacker),
      EquipmentBonuses.hp_drain_percent(attacker)
    )
  end
end
