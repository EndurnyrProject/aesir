defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Readycounter do
  @moduledoc "Held Counter Kick Stance, cleared on logout but not on death."

  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_readycounter,
    no_dispel: true,
    no_clear_buff: false,
    remove_on_death: false,
    no_save: true,
    icon: :counter_on
end
