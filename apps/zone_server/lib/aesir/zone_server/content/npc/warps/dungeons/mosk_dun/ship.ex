defmodule Aesir.ZoneServer.Content.Npc.Warps.Dungeons.MoskDun.Ship do
  @moduledoc """
  Anchored ship that takes players back to Moscovia.

  ## Behavior

  - Warps players who board it; the others keep exploring.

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
        map: "mosk_fild02",
        x: 198,
        y: 53,
        dir: 3,
        sprite: 111,
        name: "Ship",
        scope: :shared,
        unique_name: "Ship#mos_dun"
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("- You find a ship at anchor. -")
      |> next()
      |> select(["Take the ship and go back to the village.", "Explore more."])

    if choice == 1 do
      ctx
      |> mes("- You board the ship and pull at the oars. -")
      |> close2()
      |> warp("moscovia", 140, 54)
    else
      ctx
      |> mes("- That unknown area arouses your interest. -")
      |> close()
    end
  end
end
