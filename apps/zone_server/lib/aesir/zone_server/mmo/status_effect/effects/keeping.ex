defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Keeping do
  @moduledoc """
  Keeping fixes hard physical defense at 90 in both modes. It leaves soft
  defense and magic defense alone. Changing monster form ends the stance.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_keeping,
    no_dispel: false,
    no_clear_buff: false,
    properties: [:buff],
    calc_flags: [:def]

  @impl true
  def defense_step(:def, _entry, _value, _context), do: {:set, 90}
  def defense_step(:def2, _entry, value, _context), do: value
end
