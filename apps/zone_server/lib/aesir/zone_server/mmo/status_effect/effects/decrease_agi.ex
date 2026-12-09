defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.DecreaseAgi do
  @moduledoc """
  Decrease AGI (SC_DECREASEAGI).

  Lowers AGI by 2 + skill level (val2, set on apply for every holder) and
  reduces movement speed, stripping
  active speed buffs when applied. The reference's movement speed recalculation
  applies a flat `max(val, 25)` slow regardless of skill level, modelled here as
  `movement_speed: 25` (positive = slower).
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_decreaseagi,
    immunity: [:boss],
    no_dispel: false,
    no_clear_buff: false,
    clear_buff_flags: [:debuff, :remove_on_hermode],
    properties: [:debuff],
    calc_flags: [:agi, :speed],
    end_on_start: [
      :sc_cartboost,
      :sc_gn_cartboost,
      :sc_increaseagi,
      :sc_adrenaline,
      :sc_adrenaline2,
      :sc_spearquicken,
      :sc_twohandquicken,
      :sc_onehand,
      :sc_merc_quicken,
      :sc_acceleration
    ],
    conflicts_with: [:sc_speedup1],
    no_save: true,
    icon: :dec_agi

  @impl true
  def modifiers(instance, _context) do
    %{
      agi: -(2 + instance.val1),
      movement_speed: 25
    }
  end

  @impl true
  def on_apply(_target, instance, %{loaded: false}),
    do: {:ok, %{instance | val2: 2 + instance.val1}}

  def on_apply(_target, instance, _context), do: {:ok, instance}
end
