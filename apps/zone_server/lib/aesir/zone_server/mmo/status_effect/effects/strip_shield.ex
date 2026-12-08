defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.StripShield do
  @moduledoc "Divest Shield (SC_STRIPSHIELD)."

  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_stripshield,
    immunity: [:boss],
    metadata: %{strip_slot: :left_hand},
    no_dispel: true,
    no_save: true,
    no_clear_buff: false,
    clear_buff_flags: [:debuff, :remove_on_hermode],
    properties: [:debuff],
    bypass_resistance: true,
    icon: :noequipshield

  @doc """
  A non-player holder loses 15 percent of its hard DEF at this step of the
  status DEF order, after Provoke and before Fling. A player only loses the
  equipment.
  """
  @impl true
  def defense_step(:def, _entry, value, %{unit_type: type}) when type != :player,
    do: value - div(value * 15, 100)

  def defense_step(_channel, _entry, value, _context), do: value
end
