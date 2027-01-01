defmodule Aesir.ZoneServer.Content.Npc.Warps.Dungeons.MoskDun.Milestone23 do
  @moduledoc """
  Inscribed rock on the second dungeon floor that leads the brave to the third floor.

  ## Behavior

  - Warps players who step forward; the others stay where they are.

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
        x: 268,
        y: 117,
        dir: 3,
        sprite: 111,
        name: "Milestone",
        scope: :shared,
        unique_name: "Milestone#2-3"
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("- There is writing on a big rock. -")
      |> next()
      |> mes(
        "^3131FF- Those who step forward will gain honor but may die, those who step backward will have courage but may still get hurt."
      )
      |> mes("If you are truly brave, step forward. Otherwise, step back -^000000")
      |> next()
      |> select(["Step forward.", "Stay."])

    if choice == 1 do
      ctx
      |> mes("- You bravely step forward. -")
      |> close2()
      |> warp("mosk_dun03", 32, 135)
    else
      ctx
      |> mes("- You decided to stay. -")
      |> close()
    end
  end
end
