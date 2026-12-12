defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Xmas do
  @moduledoc "Xmas (SC_XMAS): the Christmas costume. The holder cannot attack or use skills."
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_xmas,
    properties: [:prevents_attack],
    flags: [:stop_attacking, :send_look],
    target_types: [:player],
    no_dispel: true,
    no_clear_buff: false,
    remove_on_death: false,
    option: :xmas
end
