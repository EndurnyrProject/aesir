defmodule Aesir.ZoneServer.Content.Npc.Warps.Dungeons.MoskDun.Milestone11 do
  @moduledoc """
  Inscribed rock near the dungeon entrance that warns visitors to turn back.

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
        x: 194,
        y: 43,
        dir: 3,
        sprite: 111,
        name: "Milestone",
        scope: :shared,
        unique_name: "Milestone#1-1"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("- There is writing on a big rock. -")
    |> next()
    |> mes("- If you want to protect your life, go back -")
    |> close()
  end
end
