defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.SitdownForce do
  @moduledoc """
  Forces a player to sit in both modes. Voluntary standing is blocked until
  the last forced sit ends, but taking damage can still stand the player.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_sitdown_force,
    no_dispel: true,
    no_clear_buff: false,
    flags: [:force_sit]
end
