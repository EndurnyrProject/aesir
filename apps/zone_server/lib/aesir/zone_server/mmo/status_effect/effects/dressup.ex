defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Dressup do
  @moduledoc "Dress Up (SC_DRESSUP): the summer dress-up costume. The holder cannot attack or use skills."
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_dressup,
    properties: [:prevents_attack],
    flags: [:stop_attacking, :send_look],
    target_types: [:player],
    no_dispel: true,
    no_clear_buff: false,
    remove_on_death: false,
    icon: :dress_up,
    option: :summer2
end
