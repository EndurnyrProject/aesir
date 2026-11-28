defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.SignumCrucis do
  @moduledoc """
  Signum Crucis (SC_SIGNUMCRUCIS).

  Reduces the target's defense by a percentage (val2). Does not stack.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_signumcrucis,
    remove_on_death: true,
    no_dispel: false,
    no_clear_buff: false,
    clear_buff_flags: [:debuff],
    properties: [:debuff],
    calc_flags: [:def],
    conflicts_with: [:sc_signumcrucis],
    prevented_by: [:sc_refresh, :sc_inspiration],
    permanent: true,
    icon: :crucis

  @impl true
  def defense_step(:def, entry, value, _context), do: value - div(value * entry.val2, 100)
  def defense_step(_channel, _entry, value, _context), do: value
end
