defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.SunComfort do
  @moduledoc "Comfort of the Sun lasts until expiry or a warp."
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_sun_comfort,
    icon: :sun_comfort,
    no_dispel: false,
    no_clear_buff: false,
    properties: [:buff],
    calc_flags: [:def2],
    target_types: [:player, :mob],
    remove_on_map_change: true

  @impl true
  def defense_step(:def2, entry, value, _), do: value + entry.val2
  def defense_step(_, _, value, _), do: value
end
