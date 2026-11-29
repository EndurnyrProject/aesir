defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Tatamigaeshi do
  @moduledoc """
  Improvised Defense (SC_TATAMIGAESHI), started on its caster by Improvised
  Defense (NJ_TATAMIGAESHI) for 3 s.

  Stops every long-range non-magic hit (weapon or misc) as a miss, after Kyrie
  Eleison, Pneuma, Basilica and Guard and before Parrying; melee and magic hits
  pass. Any change of the holder's position ends it, a step to the same cell
  and a knockback included. Identical in both modes.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_tatamigaeshi,
    no_dispel: false,
    no_clear_buff: false,
    no_save: false,
    properties: [],
    flags: [:remove_on_move]

  @impl true
  def absorb_damage(_target, instance, %{is_short: false, dmg_type: dmg_type}, _context)
      when dmg_type != :magic,
      do: {:ok, 0, instance}

  def absorb_damage(_target, instance, %{damage: damage}, _context), do: {:ok, damage, instance}
end
