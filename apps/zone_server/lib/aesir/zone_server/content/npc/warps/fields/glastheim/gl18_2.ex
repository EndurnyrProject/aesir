defmodule Aesir.ZoneServer.Content.Npc.Warps.Fields.Glastheim.Gl182 do
  @moduledoc """
  Leads from Glast Heim Prison to the castle.

  ## Behavior

  - Chooses one of four landing points with equal probability.

  ## Credits

  - Original from rAthena, authors and contributors:
    - Athena, Lupus, L0ne_W0lf and Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "gl_prison",
        x: 11,
        y: 70,
        dir: 0,
        sprite: 45,
        name: "gl18-2",
        scope: :shared,
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_talk(ctx) do
    case :rand.uniform(4) do
      1 -> warp(ctx, "gl_cas01", 163, 193)
      2 -> warp(ctx, "gl_cas01", 238, 192)
      3 -> warp(ctx, "gl_cas01", 144, 314)
      4 -> warp(ctx, "gl_cas01", 367, 301)
    end
  end
end
