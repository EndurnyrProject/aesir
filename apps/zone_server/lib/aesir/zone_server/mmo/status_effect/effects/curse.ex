defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Curse do
  @moduledoc """
  Curse (SC_CURSE).

  Drops LUK to 0, reduces ATK by 25% and slows movement. When recalculating
  movement speed, the reference takes the greater of the speed-rate penalty so
  far and 300 for curse, modelled here as `movement_speed: 300` (positive = slower). A target
  whose LUK is 0 cannot be cursed (its status defense refuses it).
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_curse,
    immunity: [:boss],
    no_dispel: false,
    no_clear_buff: false,
    properties: [:debuff],
    calc_flags: [:luk, :atk, :speed],
    prevented_by: [
      renewal: [:sc_refresh, :sc_inspiration, :sc_gvg_curse, :sc_curse, :sc_protection],
      pre_renewal: [:sc_refresh, :sc_inspiration, :sc_gvg_curse, :sc_curse]
    ],
    opt2: :curse

  @impl true
  def modifiers(_instance, _context) do
    %{luk: 0, atk_rate: -25, movement_speed: 300}
  end
end
