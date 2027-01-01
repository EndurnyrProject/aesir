defmodule Aesir.ZoneServer.Content.Npc.Warps.Cities.Yuno.Yun64 do
  @moduledoc """
  Random portal in the Juno maze.

  ## Behavior

  Warps the player to one of three equally likely destinations.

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
        x: 196,
        y: 102,
        dir: 0,
        sprite: 45,
        name: "",
        scope: :shared,
        unique_name: "#yun64",
        trigger: {1, 1}
      }
    ]

  @destinations {{169, 102}, {128, 82}, {156, 141}}

  @impl true
  def on_talk(ctx) do
    {x, y} = elem(@destinations, :rand.uniform(tuple_size(@destinations)) - 1)
    warp(ctx, "yuno_in05", x, y)
  end
end
