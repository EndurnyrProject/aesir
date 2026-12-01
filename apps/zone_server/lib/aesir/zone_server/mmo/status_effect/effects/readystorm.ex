defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Readystorm do
  @moduledoc "Held Tornado Stance, cleared on logout but not on death."

  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_readystorm,
    no_dispel: true,
    no_clear_buff: false,
    remove_on_death: false,
    no_save: true,
    icon: :stormkick_on
end
