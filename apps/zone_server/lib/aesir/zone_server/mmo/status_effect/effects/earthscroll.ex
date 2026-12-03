defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Earthscroll do
  @moduledoc """
  Earth Scroll (SC_EARTHSCROLL), started by a `/doridori` spent on a skill SP
  recovery while the player knows Happy Break, at its level, in both modes.

  While it lasts, an item claimed for an Earth Spike item cast (a delayed-use
  scroll) is kept unless a 0-99 roll falls at or below `11 - level`; every
  other item cast claims its item as usual, and the status stays either way.
  It survives death and is saved at logout; Dispel ends it.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_earthscroll,
    no_dispel: false,
    no_clear_buff: false,
    remove_on_death: false,
    properties: [:buff],
    calc_flags: [:def, :mdef, :aspd],
    icon: :earthscroll

  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage

  @earth_spike 90

  @doc """
  Whether the player's Earth Scroll keeps the item claimed for an item cast of
  `skill_id`. Only an Earth Spike cast rolls; `roll` draws the percentile
  (1..100) and defaults to the random generator.
  """
  @spec spares_item?(integer(), pos_integer(), (pos_integer() -> pos_integer())) :: boolean()
  def spares_item?(character_id, skill_id, roll \\ &:rand.uniform/1)

  def spares_item?(character_id, @earth_spike, roll) do
    case StatusStorage.get_status(:player, character_id, :sc_earthscroll) do
      %StatusEntry{val1: level} -> roll.(100) - 1 > 11 - level
      nil -> false
    end
  end

  def spares_item?(_character_id, _skill_id, _roll), do: false
end
