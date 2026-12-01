defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Readydown do
  @moduledoc "Held Heel Drop Stance, cleared on logout but not on death."

  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_readydown,
    no_dispel: true,
    no_clear_buff: false,
    remove_on_death: false,
    no_save: true,
    icon: :downkick_on
end
