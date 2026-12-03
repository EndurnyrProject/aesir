defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Shadowweapon do
  @moduledoc """
  Dark weapon endow (SC_SHADOWWEAPON), started by Mild Wind level 6.

  Endows the weapon with the dark element, replacing the other weapon endows
  (they name it in turn). Weapon Enchant (SC_ENCHANTARMS) coexists with it and
  outranks it. Unlike the Sage endows it survives a weapon swap; it is not
  saved at logout, Dispel ends it and Hermode clears it.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_shadowweapon,
    no_dispel: false,
    no_clear_buff: false,
    no_save: true,
    clear_buff_flags: [:remove_on_hermode],
    properties: [:buff],
    calc_flags: [:atk_ele],
    end_on_start: [
      :sc_encpoison,
      :sc_aspersio,
      :sc_fireweapon,
      :sc_waterweapon,
      :sc_windweapon,
      :sc_earthweapon,
      :sc_ghostweapon
    ],
    icon: :propertydark

  @impl true
  def modifiers(_instance, _context), do: %{attack_element: :shadow}
end
