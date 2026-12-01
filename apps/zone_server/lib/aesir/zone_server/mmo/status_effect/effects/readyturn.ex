defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Readyturn do
  @moduledoc "Held Roundhouse Stance, cleared on logout but not on death."

  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_readyturn,
    no_dispel: true,
    no_clear_buff: false,
    remove_on_death: false,
    no_save: true,
    icon: :turnkick_on
end
