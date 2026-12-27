defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Invincible do
  @moduledoc """
  Invincible grants infinite defense and adds 100% to the attack rate.
  Its movement and attack speed bonuses compete with other haste effects.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_invincible,
    no_dispel: true,
    no_clear_buff: false,
    flags: [:no_banishing_buster, :no_clearance],
    properties: [:buff],
    calc_flags: [:aspd, :speed],
    icon: :invincible

  @impl true
  def on_apply(_target, instance, _context),
    do: {:ok, %{instance | val2: 100, val3: 50, val4: 700}}

  @impl true
  def modifiers(instance, _context), do: %{atk_rate: instance.val2, haste_rate: instance.val3}
end
