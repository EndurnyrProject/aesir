defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.DefSet do
  @moduledoc """
  Timed numeric DEF replacement (SC_DEFSET).

  While active, both hard and soft physical defense use `val1`; ordinary
  defense status modifiers do not alter the replacement. In renewal a second application
  is rejected until the current one expires; pre-renewal treats it as an
  ordinary re-application.
  """

  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_defset,
    no_dispel: false,
    no_clear_buff: false,
    bypass_resistance: true,
    properties: [:debuff],
    calc_flags: [:def],
    prevented_by: [renewal: [:sc_defset], pre_renewal: []],
    target_types: [:player],
    icon: :set_num_def

  @impl true
  def defense_step(_channel, %{val1: set}, _value, _context), do: {:set, set}
end
