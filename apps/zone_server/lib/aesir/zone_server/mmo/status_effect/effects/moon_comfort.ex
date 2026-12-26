defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.MoonComfort do
  @moduledoc "Comfort of the Moon lasts until expiry or a warp."
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_moon_comfort,
    icon: :moon_comfort,
    no_dispel: false,
    no_clear_buff: false,
    properties: [:buff],
    calc_flags: [:flee],
    target_types: [:player, :mob],
    remove_on_map_change: true

  @impl true
  def modifiers(entry, _), do: %{flee: entry.val2}
end
