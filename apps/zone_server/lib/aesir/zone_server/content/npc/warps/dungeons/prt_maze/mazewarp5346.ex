defmodule Aesir.ZoneServer.Content.Npc.Warps.Dungeons.PrtMaze.Mazewarp5346 do
  @moduledoc """
  Teleports visitors within the Hidden Temple maze.

  ## Behavior

  - Chooses one of four landing points with equal probability.

  ## Credits

  - Original from rAthena, authors and contributors:
    - Nana and Lupus

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "prt_maze03",
        x: 139,
        y: 45,
        dir: 0,
        sprite: 45,
        name: "",
        scope: :shared,
        unique_name: "#mazewarp5346",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_talk(ctx) do
    case :rand.uniform(4) do
      1 -> warp(ctx, "prt_maze03", 98, 151)
      2 -> warp(ctx, "prt_maze03", 137, 128)
      3 -> warp(ctx, "prt_maze03", 14, 71)
      4 -> warp(ctx, "prt_maze03", 54, 8)
    end
  end
end
