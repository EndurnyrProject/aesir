defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Spurt do
  @moduledoc """
  Spurt (SC_SPURT), the burst a deliberate stop from Running grants.

  In renewal and pre-renewal it adds 10 STR. It is not saved at logout, ends
  under Hermode and ends the moment its holder wields a weapon.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_spurt,
    no_dispel: false,
    no_clear_buff: false,
    clear_buff_flags: [:remove_on_hermode],
    properties: [:buff],
    calc_flags: [:str],
    no_save: true,
    require_weapon: [:fist],
    icon: :strup

  @impl true
  def modifiers(_instance, _context), do: %{str: 10}
end
