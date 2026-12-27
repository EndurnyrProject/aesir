defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Orcish do
  @moduledoc "Orcish changes the holder's appearance without changing race or stats."
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_orcish,
    no_dispel: false,
    no_clear_buff: false,
    clear_buff_flags: [:debuff],
    properties: [:debuff],
    option: :orcish
end
