defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.AspdPotion3 do
  @moduledoc """
  Attack-speed potion, infinity tier (SC_ASPDPOTION3). `AspdPotion` holds the attack
  speed it gives.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_aspdpotion3,
    no_dispel: false,
    no_clear_buff: false,
    overlap_ignore_level: true,
    flags: [:no_clearance],
    clear_buff_flags: [:remove_on_hermode],
    properties: [:buff],
    calc_flags: [:aspd],
    icon: :atthaste_infinity

  alias Aesir.ZoneServer.Mmo.StatusEffect.AspdPotion

  @impl true
  def modifiers(instance, context), do: AspdPotion.modifiers(3, instance, context)
end
