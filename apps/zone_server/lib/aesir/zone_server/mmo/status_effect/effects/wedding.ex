defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Wedding do
  @moduledoc """
  Wedding (SC_WEDDING): the wedding costume. The holder cannot attack or use
  skills and walks at least 100% slower, modelled as `movement_speed: 100`
  (positive = slower).
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_wedding,
    properties: [:prevents_attack],
    calc_flags: [:speed],
    flags: [:stop_attacking, :send_look],
    target_types: [:player],
    no_dispel: true,
    no_clear_buff: false,
    remove_on_death: false,
    option: :wedding

  @impl true
  def modifiers(_instance, _context), do: %{movement_speed: 100}
end
