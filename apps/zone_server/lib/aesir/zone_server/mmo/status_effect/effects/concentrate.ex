defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Concentrate do
  @moduledoc """
  Improve Concentration (SC_CONCENTRATE).

  Raises AGI and DEX by a percentage (val2) of the holder's own stat, read when
  the stats are calculated: allocated points, job, passive skill and worn item
  bonuses count; cards, random options, the pet and foods do not. Quagmire
  blocks it and ends it.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_concentrate,
    no_dispel: false,
    no_clear_buff: false,
    clear_buff_flags: [:remove_on_hermode],
    properties: [:buff],
    calc_flags: [:agi, :dex],
    end_on_start: [:sc_poison, :sc_truesight],
    conflicts_with: [:sc_quagmire],
    icon: :concentration

  @impl true
  def modifiers(%{val2: percent}, _context),
    do: %{{:own_percent, :agi} => percent, {:own_percent, :dex} => percent}
end
