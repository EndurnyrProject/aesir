defmodule Aesir.ZoneServer.Content.Npc.Warps.Fields.Jawaii.Jawaiiwarp006 do
  @moduledoc """
  Checks marriage at the Jawaii exit.

  ## Behavior

  - Lets married visitors through to Jawaii and sends everyone else back inside.

  ## Credits

  - Original from rAthena, authors and contributors:
    - Muad Dib, Darkchild, MasterOfMuppets, Zoc and Komurka

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "jawaii_in",
        x: 27,
        y: 91,
        dir: 4,
        sprite: 45,
        name: "jawaiiwarp006",
        scope: :shared,
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_talk(ctx) do
    if getpartnerid(ctx) > 0 do
      warp(ctx, "jawaii", 192, 218)
    else
      warp(ctx, "jawaii_in", 27, 94)
    end
  end
end
