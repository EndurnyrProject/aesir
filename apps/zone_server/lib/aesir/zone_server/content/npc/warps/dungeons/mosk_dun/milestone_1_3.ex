defmodule Aesir.ZoneServer.Content.Npc.Warps.Dungeons.MoskDun.Milestone13 do
  @moduledoc """
  Inscribed rock on the first dungeon floor that leads the brave to the third floor.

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
        x: 264,
        y: 191,
        dir: 3,
        sprite: 111,
        name: "Milestone",
        scope: :shared,
        unique_name: "Milestone#1-3"
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("- There is writing on a big rock. -")
      |> next()
      |> mes(
        "^3131FF- Those who advance may get hurt but are brave of heart and those who move back will remain safe."
      )
      |> mes("If you are brave, then take a step forward. Otherwise, step back. -^000000")
      |> next()
      |> select(["Step forward.", "Stay."])

    if choice == 1 do
      ctx
      |> mes("- You follow the way before you. -")
      |> close2()
      |> warp("mosk_dun03", 117, 36)
    else
      ctx
      |> mes("- You decide to stay. -")
      |> close()
    end
  end
end
