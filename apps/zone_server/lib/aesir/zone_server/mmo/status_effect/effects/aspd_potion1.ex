defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.AspdPotion1 do
  @moduledoc """
  Attack-speed potion, tier 1 (SC_ASPDPOTION1). `AspdPotion` holds the attack
  speed it gives.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_aspdpotion1,
    no_dispel: false,
    no_clear_buff: false,
    overlap_ignore_level: true,
    flags: [:no_clearance],
    clear_buff_flags: [:remove_on_hermode],
    properties: [:buff],
    calc_flags: [:aspd],
    icon: :atthaste_potion2

  alias Aesir.ZoneServer.Mmo.StatusEffect.AspdPotion

  @impl true
  def modifiers(instance, context), do: AspdPotion.modifiers(1, instance, context)
end
