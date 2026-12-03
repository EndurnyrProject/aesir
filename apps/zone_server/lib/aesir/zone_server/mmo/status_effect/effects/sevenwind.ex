defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Sevenwind do
  @moduledoc """
  Mild Wind marker (SC_SEVENWIND), started by Mild Wind beside its endow.

  In renewal a player holding it attributes each hand's status ATK with that
  hand's weapon element (endow included) instead of neutral. Classic attacks
  never read it. It has no icon, survives death, Dispel and buff clearing,
  and is saved at logout.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_sevenwind,
    no_dispel: true,
    no_clear_buff: false,
    remove_on_death: false,
    properties: [:buff]

  @impl true
  def modifiers(_instance, %{unit_type: :player}), do: %{status_atk_weapon_element: true}
  def modifiers(_instance, _context), do: %{}
end
