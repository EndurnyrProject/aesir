defmodule Aesir.ZoneServer.Content.Npc.Warps.Dungeons.MoskDun.Milestone21 do
  @moduledoc """
  Inscribed rock on the second dungeon floor that leads back to the first floor.

  ## Behavior

  - Warps players who go back; the others stay where they are.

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
        map: "mosk_dun02",
        x: 168,
        y: 28,
        dir: 3,
        sprite: 111,
        name: "Milestone",
        scope: :shared,
        unique_name: "Milestone#2-1"
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("- There is writing on a big rock. -")
      |> next()
      |> mes(
        "^3131FF- Those who advance may get hurt but are valorous of heart and those who move back will remain safe."
      )
      |> mes("If you valorous, then take a step forward. Otherwise, step back. -^000000")
      |> next()
      |> select(["Go back.", "Stay."])

    if choice == 1 do
      ctx
      |> mes("- You sense danger and decide to go back -")
      |> close2()
      |> warp("mosk_dun01", 201, 269)
    else
      ctx
      |> mes("- You decided to stay. -")
      |> close()
    end
  end
end
