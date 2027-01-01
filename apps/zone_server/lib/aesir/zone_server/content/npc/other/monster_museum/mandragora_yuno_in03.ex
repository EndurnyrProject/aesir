defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.MandragoraYunoIn03 do
  @moduledoc """
  Describes the Mandragora exhibit at the Monster Museum.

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
        x: 46,
        y: 105,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#MANDRAGORA"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes(" Scientific name : Mandragora")
    |> mes(" Size : Medium")
    |> mes(" Attribute : Earth")
    |> next()
    |> mes("Explanation :")
    |> mes("An insectivore that swallows")
    |> mes("anything alive. When it finds")
    |> mes("its prey, it strikes it first")
    |> mes("with a long tentacle to")
    |> mes("to paralyze it.")
    |> next()
    |> mes("Once paralyzed, its prey is")
    |> mes("put in a large tube attached")
    |> mes("to its body where it is slowly")
    |> mes("digested. Although this tube")
    |> mes("has a skull mark, Mandragora")
    |> mes("does not actually contain any")
    |> mes("poison.")
    |> next()
    |> mes("This digestive tube")
    |> mes("apparatus also has a very unique,")
    |> mes("but disgusting smell that is far")
    |> mes("from useful in attracting prey.")
    |> close()
  end
end
