defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Rebirth do
  @moduledoc "Rebirth holds a one-time monster revival at 20% of maximum HP per cast level."
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_rebirth,
    no_dispel: false,
    no_clear_buff: false,
    permanent: true,
    remove_on_death: true,
    properties: [:buff]

  @impl true
  def on_apply(_target, instance, _context), do: {:ok, %{instance | val2: 20 * instance.val1}}
end
