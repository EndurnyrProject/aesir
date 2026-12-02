defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Run do
  @moduledoc """
  Running (SC_RUN), TaeKwon's sprint along the direction its holder faced as it
  started (`val2`), at the Running level (`val1`).

  In renewal and pre-renewal it lasts until something ends it, gives the
  strongest 55 percent movement haste, and while held damage never stops the
  holder's walk. Starting it sets the holder running (`Running.started/1`);
  `val4` is 1 once the holder runs, 0 before and after a collision. Ending it
  stops the run walk where the holder stands, and grants Spurt when the holder
  was still running, Running is level 7 or more, it ran for at most a second,
  and a player holder wields no weapon in either hand. It is not saved, ends on
  a warp and under Hermode, and Dispel and death end it.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_run,
    permanent: true,
    remove_on_death: true,
    no_save: true,
    no_dispel: false,
    no_clear_buff: false,
    clear_buff_flags: [:remove_on_hermode],
    remove_on_map_change: true,
    properties: [:buff],
    calc_flags: [:speed],
    icon: :run

  alias Aesir.ZoneServer.Mmo.Skill.TaekwonRunning, as: Running

  @impl true
  def modifiers(_instance, _context), do: %{haste_rate: 55}

  @impl true
  def on_apply(target, instance, _context) do
    :ok = Running.started(target)
    {:ok, instance}
  end

  @impl true
  def on_expire(target, instance, context), do: Running.ended(target, instance, context)
end
