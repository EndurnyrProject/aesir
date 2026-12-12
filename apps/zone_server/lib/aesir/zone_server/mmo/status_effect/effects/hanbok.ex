defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Hanbok do
  @moduledoc "Hanbok (SC_HANBOK): the Hanbok costume. The holder cannot attack or use skills."
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_hanbok,
    properties: [:prevents_attack],
    flags: [:stop_attacking, :send_look],
    target_types: [:player],
    no_dispel: true,
    no_clear_buff: true,
    remove_on_death: false,
    option: :hanbok
end
