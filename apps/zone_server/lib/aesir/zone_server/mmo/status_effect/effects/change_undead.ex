defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.ChangeUndead do
  @moduledoc """
  Undead Attribute Change gives the holder undead level 1 defense and removes
  Blessing and Increase AGI. A transformed player takes a point of damage
  instead of receiving either buff while above one HP.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_changeundead,
    no_dispel: false,
    no_clear_buff: false,
    no_save: true,
    clear_buff_flags: [:debuff, :remove_on_hermode],
    properties: [:debuff],
    calc_flags: [:def_ele],
    end_on_start: [:sc_blessing, :sc_increaseagi],
    opt3: :undead,
    icon: :propertyundead

  @impl true
  def modifiers(_instance, _context), do: %{element_override: {:undead, 1}}
end
