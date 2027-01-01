defmodule Aesir.ZoneServer.Content.Npc.Warps.Dungeons.MoskDun.Milestone31 do
  @moduledoc """
  Inscribed rock on the third dungeon floor that leads back to the first floor.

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
        map: "mosk_dun03",
        x: 119,
        y: 46,
        dir: 3,
        sprite: 111,
        name: "Milestone",
        scope: :shared,
        unique_name: "Milestone#3-1"
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("There is writing on a big rock.")
      |> next()
      |> mes(
        "^3131FF- Those who stay may die but will gain honor, those who go back may get hurt but will gain courage."
      )
      |> mes(
        "Those who are afraid of the death will go back, otherwise step forward and stay. -^000000"
      )
      |> next()
      |> select(["Go back.", "Stay."])

    if choice == 1 do
      ctx
      |> mes("- You sense danger and decide to go back -")
      |> close2()
      |> warp("mosk_dun01", 257, 190)
    else
      ctx
      |> mes("- You decided to stay. -")
      |> close()
    end
  end
end
