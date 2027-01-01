defmodule Aesir.ZoneServer.Content.Npc.Warps.Dungeons.MoskDun.Milestone1 do
  @moduledoc """
  Inscribed rock on the first dungeon floor that points travelers north.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Kisuka
    - $ephiroth
    - Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "mosk_dun01",
        x: 170,
        y: 164,
        dir: 3,
        sprite: 111,
        name: "Milestone",
        scope: :shared,
        unique_name: "Milestone#1"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("- There is writing on a big rock. -")
    |> next()
    |> mes("^3131FF- Those who serve the Sun will die, Go to the North. -^000000")
    |> close()
  end
end
