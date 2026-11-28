defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.IncDefRate do
  @moduledoc """
  DEF rate modifier (SC_INCDEFRATE).

  Adds `val1` percent to DEF; negative values (Gospel's -100% curse) reduce it.
  Val1-driven, no icon; granted by Gospel and by item scripts. Identical in both
  game modes.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_incdefrate,
    remove_on_death: false,
    no_dispel: true,
    no_clear_buff: true,
    properties: [:buff],
    calc_flags: [:def_rate]

  @impl true
  def defense_step(:def, entry, value, _context), do: value + div(value * entry.val1, 100)
  def defense_step(_channel, _entry, value, _context), do: value
end
