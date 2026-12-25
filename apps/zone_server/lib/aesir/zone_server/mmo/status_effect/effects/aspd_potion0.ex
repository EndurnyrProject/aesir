defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.AspdPotion0 do
  @moduledoc """
  Attack-speed potion, tier 0 (SC_ASPDPOTION0). `AspdPotion` holds the attack
  speed it gives.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_aspdpotion0,
    no_dispel: false,
    no_clear_buff: false,
    overlap_ignore_level: true,
    flags: [:no_clearance],
    properties: [:buff],
    calc_flags: [:aspd],
    icon: :atthaste_potion1

  alias Aesir.ZoneServer.Mmo.StatusEffect.AspdPotion

  @impl true
  def modifiers(instance, context), do: AspdPotion.modifiers(0, instance, context)
end
