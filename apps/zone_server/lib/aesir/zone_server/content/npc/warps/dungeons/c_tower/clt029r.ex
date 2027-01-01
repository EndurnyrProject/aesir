defmodule Aesir.ZoneServer.Content.Npc.Warps.Dungeons.CTower.Clt029r do
  @moduledoc """
  Random portal in the Al de Baran Clock Tower.

  ## Behavior

  Warps the player to one of four equally likely destinations.

  ## Credits

  - Original from rAthena, authors and contributors
    - Nana
    - L0ne_W0lf

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "c_tower4",
        x: 142,
        y: 151,
        dir: 4,
        sprite: 45,
        name: "clt029r",
        scope: :shared,
        trigger: {0, 0}
      }
    ]

  @destinations {
    {"c_tower3", 168, 252},
    {"alde_dun02", 262, 41},
    {"c_tower4", 73, 154},
    {"c_tower4", 140, 149}
  }

  @impl true
  def on_talk(ctx) do
    {map, x, y} = elem(@destinations, :rand.uniform(tuple_size(@destinations)) - 1)
    warp(ctx, map, x, y)
  end
end
