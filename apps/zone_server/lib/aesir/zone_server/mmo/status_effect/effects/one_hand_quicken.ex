defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.OneHandQuicken do
  @moduledoc """
  Grants seven in the fixed attack speed group in renewal and a 30 percent
  attack speed rate in classic, with no accuracy or critical bonus. Starts
  only without Decrease AGI, clears attack speed potions and ends when the
  holder no longer wields a one-handed sword in either hand.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_onehand,
    no_dispel: false,
    no_clear_buff: false,
    no_save: true,
    flags: [:no_clearance],
    clear_buff_flags: [:remove_on_hermode],
    properties: [:buff],
    calc_flags: [:aspd],
    require_weapon: [:one_handed_sword],
    conflicts_with: [:sc_decreaseagi],
    end_on_start: [:sc_aspdpotion0, :sc_aspdpotion1, :sc_aspdpotion2, :sc_aspdpotion3],
    icon: :onehandquicken,
    opt3: :quicken

  alias Aesir.Commons.GameMode

  @impl true
  def on_apply(_target, instance, %{loaded: false}) do
    {:ok, %{instance | val2: 300 + 20 * max(instance.val1 - 10, 0)}}
  end

  def on_apply(_target, instance, _context), do: {:ok, instance}

  @impl true
  def modifiers(instance, _context) do
    case GameMode.mode() do
      :renewal -> %{aspd_fixed_max: 7}
      :pre_renewal -> %{aspd_rate_max: div(instance.val2, 10)}
    end
  end
end
