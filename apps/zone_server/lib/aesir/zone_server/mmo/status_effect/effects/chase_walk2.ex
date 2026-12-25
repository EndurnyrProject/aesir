defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.ChaseWalk2 do
  @moduledoc """
  Chase Walk's STR bonus adds `2 ** (level - 1)` STR in both modes, from 1
  at Chase Walk level 1 to 16 at level 5. It lasts 30 s, or 300 s if the holder
  had the Rogue link at the drain that granted it. It is not saved at logout
  and ends on a map change or under Hermode.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_chasewalk2,
    no_dispel: true,
    no_clear_buff: false,
    clear_buff_flags: [:remove_on_hermode],
    flags: [:no_clearance, :no_banishing_buster],
    properties: [:buff],
    calc_flags: [:str],
    no_save: true,
    remove_on_map_change: true,
    icon: :chasewalk2

  alias Aesir.ZoneServer.Mmo.StatusEntry

  @impl true
  @spec modifiers(StatusEntry.t(), map()) :: %{str: integer()}
  def modifiers(%StatusEntry{val1: str}, _context), do: %{str: str}
end
