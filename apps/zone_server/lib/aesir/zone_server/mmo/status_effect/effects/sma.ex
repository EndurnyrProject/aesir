defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Sma do
  @moduledoc "Shows that Esma is ready to cast. Dispell and buff clearing leave it intact."

  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_sma,
    no_dispel: true,
    no_clear_buff: true,
    flags: [:no_banishing_buster, :no_clearance],
    icon: :sma_ready
end
