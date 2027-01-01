defmodule Aesir.ZoneServer.Content.Npc.Warps.Dungeons.CTower.Clt030r do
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
        x: 151,
        y: 96,
        dir: 4,
        sprite: 45,
        name: "clt030r",
        scope: :shared,
        trigger: {0, 0}
      }
    ]

  @destinations {
    {"c_tower2", 228, 267},
    {"alde_dun03", 130, 130},
    {"c_tower3", 252, 29},
    {"c_tower4", 152, 95}
  }

  @impl true
  def on_talk(ctx) do
    {map, x, y} = elem(@destinations, :rand.uniform(tuple_size(@destinations)) - 1)
    warp(ctx, map, x, y)
  end
end
