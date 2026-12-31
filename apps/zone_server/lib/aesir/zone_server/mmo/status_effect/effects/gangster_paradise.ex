defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.GangsterParadise do
  @moduledoc """
  The protection Slyness gives Rogues seated together. Only a settlement of the
  sitting bonuses ends it (`Handlers.SitHandler`): a holder that dies keeps it,
  revived too.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_gangsterparadise,
    icon: nil,
    no_dispel: true,
    no_clear_buff: true,
    engine_only: true,
    no_save: true,
    remove_on_death: false,
    bypass_resistance: true
end
