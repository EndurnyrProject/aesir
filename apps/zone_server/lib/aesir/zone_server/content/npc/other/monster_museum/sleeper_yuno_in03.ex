defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.SleeperYunoIn03 do
  @moduledoc """
  Describes the Sleeper exhibit at the Monster Museum.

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
        x: 35,
        y: 122,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#SLEEPER"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes(" Scientific name : Sleeper")
    |> mes(" Size : Medium")
    |> mes(" Attribute : Earth")
    |> next()
    |> mes("Explanation :")
    |> mes("Unidentified sand creature.")
    |> mes("Usually it stays under the earth,")
    |> mes("but when travellers step on the")
    |> mes("sand, it may abruptly")
    |> mes("appear to attack them.")
    |> next()
    |> mes("It's smaller than Sandman and can")
    |> mes("cause indirect attacks by causing a sand storm.")
    |> close()
  end
end
