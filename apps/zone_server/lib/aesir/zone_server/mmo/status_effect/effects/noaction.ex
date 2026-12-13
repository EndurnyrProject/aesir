defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Noaction do
  @moduledoc """
  No Action (SC_NOACTION), Roundhouse Kick's hold on the monsters its splash
  pushes.

  The holder cannot move, attack, use skills, pick up items, sit or stand, and stops
  attacking when it starts. It has no defense recipe, so its chance alone
  decides it; bosses resist it. Not saved; survives death, Dispel, buff clears,
  Clearance and Banishing Buster. Identical in renewal and pre-renewal.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_noaction,
    no_dispel: true,
    no_clear_buff: true,
    properties: [:prevents_movement, :prevents_skills, :prevents_attack],
    flags: [
      :no_move,
      :no_attack,
      :no_skill,
      :no_pick_item,
      :no_interact,
      :stop_attacking,
      :no_clearance,
      :no_banishing_buster
    ],
    immunity: [:boss],
    no_save: true,
    remove_on_death: false,
    icon: :noaction
end
