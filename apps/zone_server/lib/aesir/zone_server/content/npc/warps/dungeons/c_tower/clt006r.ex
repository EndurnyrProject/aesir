defmodule Aesir.ZoneServer.Content.Npc.Warps.Dungeons.CTower.Clt006r do
  @moduledoc """
  Random portal in the Al de Baran Clock Tower.

  ## Behavior

  Warps the player to one of three equally likely destinations.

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
        map: "c_tower2",
        x: 13,
        y: 288,
        dir: 4,
        sprite: 45,
        name: "clt006r",
        scope: :shared,
        trigger: {1, 1}
      }
    ]

  @destinations {
    {"c_tower2", 13, 282},
    {"alde_dun03", 175, 131},
    {"c_tower3", 235, 7}
  }

  @impl true
  def on_talk(ctx) do
    {map, x, y} = elem(@destinations, :rand.uniform(tuple_size(@destinations)) - 1)
    warp(ctx, map, x, y)
  end
end
