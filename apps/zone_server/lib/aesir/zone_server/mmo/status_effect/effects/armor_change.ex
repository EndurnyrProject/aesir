defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.ArmorChange do
  @moduledoc """
  Stone Skin and Anti Magic share a single status. In both modes one damage
  type loses 20% per effective level and the other gains as much. Only the
  adjustment is truncated. Neither defense stat changes.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_armorchange,
    no_dispel: false,
    no_clear_buff: false,
    properties: [:buff],
    calc_flags: [:def, :mdef]

  alias Aesir.ZoneServer.Mmo.Combat.DamageShared

  @anti_magic 676

  @impl true
  def on_apply(_target, instance, _context) do
    level = 1 + rem(instance.val1 - 1, 5)
    weapon_rate = if instance.val2 == @anti_magic, do: -20 * level, else: 20 * level
    {:ok, %{instance | val1: level, val2: weapon_rate, val3: -weapon_rate}}
  end

  @impl true
  def absorb_damage(_target, instance, %{damage: damage} = hit, _context) do
    rate =
      cond do
        DamageShared.weapon_hit?(hit) -> instance.val2
        hit[:dmg_type] == :magic -> instance.val3
        true -> 0
      end

    {:ok, damage - div(damage * rate, 100), instance}
  end
end
