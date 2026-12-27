defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.BrokenArmor do
  @moduledoc """
  Broken Armor has no timer but ends on death. Removing the icon does not
  repair an item. Only the wearer's session changes the item's condition.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_brokenarmor,
    no_dispel: false,
    no_clear_buff: false,
    permanent: true,
    remove_on_death: true,
    icon: :brokenarmor
end
