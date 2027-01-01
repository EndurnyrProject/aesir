defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.RafflesiaYunoIn03 do
  @moduledoc """
  Describes the Rafflesia exhibit at the Monster Museum.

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
        y: 112,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#RAFFLESIA"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes(" Scientific name : Rafflesia")
    |> mes(" Size : Small")
    |> mes(" Attribute : Earth")
    |> next()
    |> mes("Explanation :")
    |> mes("A puffy, leafy monster")
    |> mes("threatened with extinction.")
    |> mes("Rafflesia is the rarest")
    |> mes("monster in Midgard and")
    |> mes("is thus protected by law.")
    |> next()
    |> mes("Due to this situation, most Sages")
    |> mes("are having a hard time to")
    |> mes("research this monster.")
    |> mes("However, a few Sages are")
    |> mes("currently seeking methods to")
    |> mes("cultivate and save the Rafflesias.")
    |> close()
  end
end
