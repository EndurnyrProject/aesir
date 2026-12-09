defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.StripArmor do
  @moduledoc "Divest Armor (SC_STRIPARMOR)."

  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_striparmor,
    immunity: [:boss],
    metadata: %{strip_slot: :armor},
    no_dispel: true,
    no_save: true,
    no_clear_buff: false,
    clear_buff_flags: [:debuff, :remove_on_hermode],
    properties: [:debuff],
    bypass_resistance: true,
    calc_flags: [:vit],
    icon: :noequiparmor

  @doc """
  A homunculus holder loses 40 percent (val2) of its VIT after its additive
  bonuses, in its calculated stats; a monster's val2 is set before it is
  stored, and a player only loses the equipment.
  """
  @impl true
  def on_apply({:homunculus, _id}, instance, %{loaded: false}),
    do: {:ok, %{instance | val2: 40}}

  def on_apply(_target, instance, _context), do: {:ok, instance}
end
