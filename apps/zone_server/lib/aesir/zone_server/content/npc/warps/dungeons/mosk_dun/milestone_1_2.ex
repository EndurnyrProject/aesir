defmodule Aesir.ZoneServer.Content.Npc.Warps.Dungeons.MoskDun.Milestone12 do
  @moduledoc """
  Inscribed rock on the first dungeon floor that leads the courageous to the second floor.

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
        map: "mosk_dun01",
        x: 207,
        y: 276,
        dir: 3,
        sprite: 111,
        name: "Milestone",
        scope: :shared,
        unique_name: "Milestone#1-2"
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("- There is writing on a big rock. -")
      |> next()
      |> mes(
        "^3131FF- Those who advance may get hurt but are courageous of heart and those who move back will remain safe."
      )
      |> mes("If you have courage, step forward. Otherwise, step backward. -^000000")
      |> next()
      |> select(["Step forward.", "Stay."])

    if choice == 1 do
      ctx
      |> mes("- You follow the way before you. -")
      |> close2()
      |> warp("mosk_dun02", 165, 30)
    else
      ctx
      |> mes("- You won't advance. -")
      |> close()
    end
  end
end
