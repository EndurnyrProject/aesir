defmodule Aesir.ZoneServer.Content.Npc.Warps.Dungeons.AldeDun.Ald022r do
  @moduledoc """
  Random portal in Al de Baran’s underground dungeon.

  ## Behavior

  Warps the player to one of four equally likely destinations.

  ## Credits

  - Original from rAthena, authors and contributors
    - Nana
    - Lupus
    - Silent
    - L0ne_W0lf

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "alde_dun04",
        x: 80,
        y: 34,
        dir: 4,
        sprite: 45,
        name: "ald022r",
        scope: :shared,
        trigger: {1, 1}
      }
    ]

  @destinations {
    {"c_tower2", 13, 282},
    {"alde_dun03", 175, 131},
    {"c_tower3", 235, 7},
    {"alde_dun04", 84, 36}
  }

  @impl true
  def on_talk(ctx) do
    {map, x, y} = elem(@destinations, :rand.uniform(tuple_size(@destinations)) - 1)
    warp(ctx, map, x, y)
  end
end
