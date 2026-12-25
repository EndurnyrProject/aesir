defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Kaizel do
  @moduledoc """
  Kaizel (SC_KAIZEL), the revival Kaizel (SL_KAIZEL) gives its target, in both
  modes.

  `val2` is the percent of max HP its holder is revived with, 10 per level. The
  holder's own death answers it (`RevivalHandler.kaizel/3`), except on GvG maps;
  the death ends it either way. A logout keeps it.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_kaizel,
    no_dispel: false,
    no_clear_buff: false,
    properties: [:buff],
    icon: :kaizel

  @impl true
  def on_apply(_target, %{val1: level} = instance, _context),
    do: {:ok, %{instance | val2: 10 * level}}
end
