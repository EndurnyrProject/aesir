defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.ChepetYunoIn03 do
  @moduledoc """
  Describes the Chepet exhibit at the Monster Museum.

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
        y: 27,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#CHEPET"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes(" Scientific name : Chepet")
    |> mes(" Size : Medium")
    |> mes(" Attribute : Fire")
    |> next()
    |> mes("Explanation :")
    |> mes("An evil creature hiding in a")
    |> mes("pretty doll. It attacks passersby")
    |> mes("by striking matchsticks held in")
    |> mes("the doll's hand. A very rare")
    |> mes("monster since it dwells in")
    |> mes("only a few places.")
    |> close()
  end
end
