defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.FurSeal do
  @moduledoc """
  Describes the Seal exhibit at the Monster Museum.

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
        x: 33,
        y: 27,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#FUR_SEAL"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes("Scientific name : Seal")
    |> mes("Size : Medium")
    |> mes("Attribute : Water")
    |> next()
    |> mes("Explanation :")
    |> mes("When you take a look at this")
    |> mes("monster carefully, you will find")
    |> mes("that it's not actually a seal but")
    |> mes("an unidentified monster hiding")
    |> mes("inside the seal-like leather")
    |> mes("clothing.")
    |> next()
    |> mes("It is rumored that the monster")
    |> mes("wears this clothing in order")
    |> mes("to protect its sensitive skin")
    |> mes("from the weather. The Seal's")
    |> mes("clothing is a very good material")
    |> mes("for people to produce winter coats.")
    |> close()
  end
end
