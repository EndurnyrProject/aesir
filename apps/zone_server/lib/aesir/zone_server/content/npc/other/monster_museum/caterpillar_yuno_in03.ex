defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.CaterpillarYunoIn03 do
  @moduledoc """
  Describes the Caterpillar exhibit at the Monster Museum.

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
        x: 18,
        y: 100,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#CATERPILLAR"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes(" Scientific name : Caterpillar")
    |> mes(" Size : Small")
    |> mes(" Attribute : Earth")
    |> next()
    |> mes("Explanation :")
    |> mes("Although the eyes of this creature")
    |> mes("have atrophied due to living under")
    |> mes("the earth, it uses a feeler and")
    |> mes("appendices on its body to sense")
    |> mes("objects in its dark surroundings.")
    |> next()
    |> mes("Caterpillar is rumored to be the")
    |> mes("larva of Creamy Fear, the advanced")
    |> mes("Creamy.")
    |> close()
  end
end
