defmodule Aesir.ZoneServer.Content.Npc.Warps.Cities.Yuno.Yun67 do
  @moduledoc """
  Random portal in the Juno maze.

  ## Behavior

  Warps the player to one of two equally likely destinations.

  ## Credits

  - Original from rAthena, authors and contributors
    - Nana
    - Sara-chan
    - Lupus
    - Dr.Evil
    - Musashiden
    - SinSloth
    - JohnnyPlayy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "yuno_in05",
        x: 181,
        y: 91,
        dir: 0,
        sprite: 45,
        name: "",
        scope: :shared,
        unique_name: "#yun67",
        trigger: {1, 1}
      }
    ]

  @destinations {{176, 48}, {181, 112}}

  @impl true
  def on_talk(ctx) do
    {x, y} = elem(@destinations, :rand.uniform(tuple_size(@destinations)) - 1)
    warp(ctx, "yuno_in05", x, y)
  end
end
