defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Swoo do
  @moduledoc "Slows walking by 300 percent. A status-immune monster keeps it for one fifth of the time."
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_swoo,
    no_dispel: false,
    no_clear_buff: false,
    calc_flags: [:speed],
    icon: :swoo,
    opt3: :overthrust

  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @impl true
  def modifiers(_entry, _context), do: %{movement_speed: 300}

  @impl true
  def resolve_duration({:mob, id}, entry, duration) do
    case UnitRegistry.get_unit(:mob, id) do
      {:ok, {MobState, mob, _pid}} ->
        {if(MobState.status_immune?(mob), do: div(duration, 5), else: duration), entry}

      _missing ->
        {duration, entry}
    end
  end

  def resolve_duration(_target, entry, duration), do: {duration, entry}
end
