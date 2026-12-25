defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.AspdPotion2 do
  @moduledoc """
  Attack-speed potion, tier 2 (SC_ASPDPOTION2). `AspdPotion` holds the attack
  speed it gives.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_aspdpotion2,
    no_dispel: false,
    no_clear_buff: false,
    overlap_ignore_level: true,
    clear_buff_flags: [:remove_on_hermode],
    properties: [:buff],
    calc_flags: [:aspd],
    icon: :atthaste_potion3

  alias Aesir.ZoneServer.Mmo.StatusEffect.AspdPotion

  @impl true
  def modifiers(instance, context), do: AspdPotion.modifiers(2, instance, context)
end
