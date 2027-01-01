defmodule Aesir.ZoneServer.Content.Npc.Warps.Dungeons.AldeDun.Ald008r do
  @moduledoc """
  Random portal in Al de Baran’s underground dungeon.

  ## Behavior

  Warps the player to one of two equally likely destinations.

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
        map: "alde_dun02",
        x: 267,
        y: 41,
        dir: 4,
        sprite: 45,
        name: "ald008r",
        scope: :shared,
        trigger: {1, 1}
      }
    ]

  @destinations {
    {"alde_dun02", 262, 141},
    {"c_tower3", 168, 252}
  }

  @impl true
  def on_talk(ctx) do
    {map, x, y} = elem(@destinations, :rand.uniform(tuple_size(@destinations)) - 1)
    warp(ctx, map, x, y)
  end
end
