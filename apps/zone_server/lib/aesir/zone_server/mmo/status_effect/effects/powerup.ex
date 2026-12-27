defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Powerup do
  @moduledoc """
  Power Up contributes to attack rate after skill scaling in pre-renewal
  and before skill scaling in renewal. Its HIT bonus applies separately
  after ordinary HIT rates and before Blind in both modes.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_powerup,
    no_dispel: true,
    no_clear_buff: true,
    flags: [:no_banishing_buster, :no_clearance],
    properties: [:buff],
    calc_flags: [:hit],
    icon: :powerup

  @impl true
  def modifiers(instance, _context),
    do: %{atk_rate: instance.val1, powerup_hit_rate: instance.val2}
end
