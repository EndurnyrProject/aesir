defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.BananaBombSitdown do
  @moduledoc """
  Banana Bomb's forced sit holds the player seated in both modes. Unlike
  Sitdown Force, it displays an icon and ends on logout.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_banana_bomb_sitdown,
    no_dispel: true,
    no_clear_buff: false,
    no_save: true,
    icon: :banana_bomb_sitdown_postdelay,
    flags: [:force_sit]
end
