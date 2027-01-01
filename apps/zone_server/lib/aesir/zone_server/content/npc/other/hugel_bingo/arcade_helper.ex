defmodule Aesir.ZoneServer.Content.Npc.Other.HugelBingo.ArcadeHelper do
  @moduledoc """
  Points visitors toward the Bingo room.

  ## Credits

  - Original from rAthena by SinSloth
  - Contributors: Yommy, Samuray22, Kisuka and Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/hugel_bingo.txt`
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "que_bingo",
        x: 49,
        y: 31,
        dir: 4,
        sprite: 47,
        name: "Arcade Helper",
        scope: :shared,
        unique_name: "Arcade Helper#1"
      },
      %{
        map: "que_bingo",
        x: 42,
        y: 31,
        dir: 4,
        sprite: 66,
        name: "Arcade Helper",
        scope: :shared,
        unique_name: "Arcade Helper#2"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Helper]")
    |> mes("If you'd like to play")
    |> mes("a game of bingo, then")
    |> mes("please proceed this way.")
    |> close()
  end
end
