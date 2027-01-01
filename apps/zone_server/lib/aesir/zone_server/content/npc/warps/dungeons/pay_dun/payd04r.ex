defmodule Aesir.ZoneServer.Content.Npc.Warps.Dungeons.PayDun.Payd04r do
  @moduledoc """
  Leads to the fifth floor of Payon Cave.

  ## Behavior

  - Chooses one of four landing points with equal probability.

  ## Credits

  - Original from rAthena, authors and contributors:
    - Nana and MasterOfMuppets

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "pay_dun03",
        x: 127,
        y: 62,
        dir: 4,
        sprite: 45,
        name: "payd04r",
        scope: :shared,
        trigger: {2, 2}
      }
    ]

  @impl true
  def on_talk(ctx) do
    case :rand.uniform(4) do
      1 -> warp(ctx, "pay_dun04", 201, 204)
      2 -> warp(ctx, "pay_dun04", 189, 43)
      3 -> warp(ctx, "pay_dun04", 43, 40)
      4 -> warp(ctx, "pay_dun04", 34, 202)
    end
  end
end
