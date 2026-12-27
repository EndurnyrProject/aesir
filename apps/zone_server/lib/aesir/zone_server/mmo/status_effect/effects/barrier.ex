defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Barrier do
  @moduledoc """
  Barrier replaces positive attack damage with one point per hit before
  any other damage status is spent. Changing monster form ends the stance.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_barrier,
    no_dispel: false,
    no_clear_buff: false,
    clear_buff_flags: [:remove_on_hermode],
    properties: [:buff],
    icon: :barrier
end
