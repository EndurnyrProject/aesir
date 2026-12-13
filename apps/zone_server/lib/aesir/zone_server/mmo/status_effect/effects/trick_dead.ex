defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.TrickDead do
  @moduledoc """
  Play Dead (SC_TRICKDEAD).

  The caster feigns death: cannot move, attack, use skills, pick up or use
  items, sit or stand, and monsters ignore them. Applied by NV_TRICKDEAD as a persistent toggle (no duration) -
  re-casting NV_TRICKDEAD removes it. Active damage breaks it, and Provoke also
  cancels it (see Provoke's `end_on_start`). It stops all regeneration.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_trickdead,
    remove_on_death: true,
    no_dispel: false,
    no_clear_buff: false,
    clear_buff_flags: [:remove_on_hermode],
    properties: [
      :prevents_movement,
      :prevents_skills,
      :prevents_attack,
      :prevents_items,
      :untargetable
    ],
    flags: [
      :no_pick_item,
      :no_interact,
      :remove_on_damaged,
      :stop_attacking
    ],
    permanent: true,
    no_save: true,
    remove_on_map_change: true,
    calc_flags: [:regen],
    icon: :trickdead,
    # NV_TRICKDEAD (143) is the only skill usable while feigning death: recasting
    # it toggles SC_TRICKDEAD off so the player stands back up.
    allow_skills: [143]

  @impl true
  def modifiers(_instance, _context), do: %{no_regen: true}
end
