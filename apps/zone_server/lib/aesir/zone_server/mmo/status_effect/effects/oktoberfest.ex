defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Oktoberfest do
  @moduledoc "Oktoberfest (SC_OKTOBERFEST): the Oktoberfest costume. The holder cannot attack or use skills."
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_oktoberfest,
    properties: [:prevents_attack],
    flags: [:stop_attacking, :send_look],
    target_types: [:player],
    no_dispel: true,
    no_clear_buff: false,
    remove_on_death: false,
    option: :oktoberfest
end
