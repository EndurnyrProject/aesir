defmodule Aesir.ZoneServer.Content.Npc.Warps.Dungeons.CTower.Clt014r do
  @moduledoc """
  Random portal in the Al de Baran Clock Tower.

  ## Behavior

  Warps the player to one of two equally likely destinations.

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
        map: "c_tower3",
        x: 163,
        y: 252,
        dir: 4,
        sprite: 45,
        name: "clt014r",
        scope: :shared,
        trigger: {1, 1}
      }
    ]

  @destinations {
    {"alde_dun02", 262, 41},
    {"c_tower3", 168, 252}
  }

  @impl true
  def on_talk(ctx) do
    {map, x, y} = elem(@destinations, :rand.uniform(tuple_size(@destinations)) - 1)
    warp(ctx, map, x, y)
  end
end
