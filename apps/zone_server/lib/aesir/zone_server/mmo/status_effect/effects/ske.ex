defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Ske do
  @moduledoc "Adds 300 points to attack percent and halves hard and soft defense."
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_ske,
    no_dispel: false,
    no_clear_buff: false,
    calc_flags: [:batk, :watk, :def, :def2],
    opt3: :energycoat

  @impl true
  def modifiers(_entry, _context), do: %{atk_rate: 300}

  @impl true
  def defense_step(:def, _entry, value, _context), do: div(value, 2)
  def defense_step(:def2, _entry, value, _context), do: value - div(value * 50, 100)
end
