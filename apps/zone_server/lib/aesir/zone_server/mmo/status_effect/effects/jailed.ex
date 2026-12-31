defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Jailed do
  @moduledoc "Confinement in online minutes, with a saved return map and cell."
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_jailed,
    overlap_ignore_level: true,
    no_dispel: true,
    no_clear_buff: true,
    remove_on_death: false,
    permanent: true,
    target_types: [:player],
    tick_interval: 60_000,
    flags: [:no_warp, :no_banishing_buster, :no_clearance]

  @doc "Serves one minute of a finite sentence."
  @spec remaining(integer()) :: non_neg_integer()
  def remaining(2_147_483_647), do: 2_147_483_647
  def remaining(minutes), do: max(0, minutes - 1)
end
