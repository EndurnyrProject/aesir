defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Nen do
  @moduledoc """
  Nen (SC_NEN), started by Soul with `val1` the skill level: +`val1` STR and
  +`val1` INT, identical in renewal and pre-renewal.

  On a monster, an undead or demon Blessing halves STR with Nen's bonus
  included, while Nen's INT is added after the halving.

  Survives Dispel, Clearance and Banishing Buster; buff clears and death end
  it; it is saved at logout.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_nen,
    no_dispel: true,
    no_clear_buff: false,
    properties: [:buff],
    calc_flags: [:str, :int],
    flags: [:no_clearance, :no_banishing_buster],
    icon: :nj_nen

  @impl true
  def modifiers(%{val1: level}, _context), do: %{str: level, int: level}
end
