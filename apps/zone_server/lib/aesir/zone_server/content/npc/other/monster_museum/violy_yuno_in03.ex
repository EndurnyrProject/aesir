defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.ViolyYunoIn03 do
  @moduledoc """
  Describes the Violy exhibit at the Monster Museum.

  ## Credits

  - Original from rAthena by Muad_Dib (The Prometheus Project) and L0ne_W0lf
  - Contributors: Lance, Haplo, Samuray22, Dr.Evil and Paradox924X

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/monster_museum.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "yuno_in03",
        x: 19,
        y: 33,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#VIOLY"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes(" Scientific name : Violy")
    |> mes(" Size : Medium")
    |> mes(" Attribute : Neutral")
    |> next()
    |> mes("Explanation :")
    |> mes("A pretty doll looking creature with beautiful golden hair.")
    |> mes(
      "Since It plays violin all the time with a peaceful look on its face, people don't realize at first that it's a monster."
    )
    |> next()
    |> mes(
      "Exercise extreme caution upon encountering a Violy. Otherwise, it will snatch your soul in no time with its charming song."
    )
    |> close()
  end
end
