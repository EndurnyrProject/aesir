defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.WeaponBreaker do
  @moduledoc """
  Weapon Breaker adds 200 per level to the holder's weapon break rate per
  10,000. It shares one roll with equipment and Shattering Strike.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_weaponbreaker,
    no_dispel: false,
    no_clear_buff: false,
    properties: [:buff]

  @impl true
  def on_apply(_target, instance, _context), do: {:ok, %{instance | val2: 200 * instance.val1}}
end
