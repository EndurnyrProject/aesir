defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.StripHelm do
  @moduledoc "Divest Helm (SC_STRIPHELM)."

  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_striphelm,
    immunity: [:boss],
    metadata: %{strip_slot: :head_top},
    no_dispel: true,
    no_save: true,
    no_clear_buff: false,
    clear_buff_flags: [:debuff, :remove_on_hermode],
    properties: [:debuff],
    bypass_resistance: true,
    calc_flags: [:int],
    icon: :noequiphelm

  @doc """
  A homunculus holder loses 40 percent (val2) of its INT after its additive
  bonuses, in its calculated stats; a monster's val2 is set before it is
  stored, and a player only loses the equipment.
  """
  @impl true
  def on_apply({:homunculus, _id}, instance, %{loaded: false}),
    do: {:ok, %{instance | val2: 40}}

  def on_apply(_target, instance, _context), do: {:ok, instance}
end
