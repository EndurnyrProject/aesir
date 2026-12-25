defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Ska do
  @moduledoc "Sets soft magic defense to 90. Renewal adds 80 soft defense; classic rolls its extra defense from 0 to 89."
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_ska,
    no_dispel: false,
    no_clear_buff: false,
    calc_flags: [:def2, :mdef2],
    opt3: :steelbody

  @impl true
  def defense_step(:def2, _entry, value, %{mode: :renewal}), do: value + 80
  def defense_step(_channel, _entry, value, _context), do: value
end
