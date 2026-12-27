defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.HellPower do
  @moduledoc "Hell Power persists through death, preventing resurrection spells and new Devotion links."
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_hellpower,
    no_dispel: true,
    no_clear_buff: false,
    remove_on_death: false,
    flags: [:no_banishing_buster, :no_clearance],
    icon: :hellpower
end
