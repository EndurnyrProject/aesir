defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Armor do
  @moduledoc """
  Monster Defender limits movement to one cell per 200 ms and divides
  long-range weapon and miscellaneous hits by eight before Energy Coat.
  The reduction and speed limit are identical in both modes.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_armor,
    no_dispel: false,
    no_clear_buff: false,
    properties: [:buff],
    calc_flags: [:speed]

  @impl true
  def modifiers(_instance, _context), do: %{walk_speed_floor: 200}

  @impl true
  def absorb_damage(
        _target,
        instance,
        %{damage: damage, is_short: false, dmg_type: type},
        _context
      )
      when type in [:physical, :misc],
      do: {:ok, div(damage, 8), instance}

  def absorb_damage(_target, instance, %{damage: damage}, _context), do: {:ok, damage, instance}
end
