defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.GospelNeutral do
  @moduledoc """
  Gospel with neither side (SC_GOSPEL started by a script without the chant's
  or the enemy slow's `val4`).

  It shows the Gospel icon and does nothing else: the reference's Gospel effects
  all read the chant's or the slow's side. As one side of the same reference
  status it meets the chant and the slow through `Gospel.overlap/3`, so a
  chanting holder never takes it and it replaces a held slow of no greater
  level. Identical in both game modes.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_gospel_neutral,
    no_dispel: false,
    no_clear_buff: false,
    clear_buff_flags: [:remove_on_hermode],
    no_save: true,
    prevented_by: [:sc_gospel],
    icon: :gospel,
    reference_status: :sc_gospel

  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Gospel

  @impl true
  defdelegate overlap(target, held, incoming), to: Gospel

  @impl true
  def script_variant(_holder_id, params),
    do: if(Gospel.script_side(params) == :none, do: {:ok, params}, else: :other)
end
