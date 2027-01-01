defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.AssulterYunoIn03 do
  @moduledoc """
  Describes the Assulter exhibit at the Monster Museum.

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
        x: 12,
        y: 45,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#ASSULTER"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes(" Scientific name : Assulter")
    |> mes(" Size : Medium")
    |> mes(" Attribute : Wind")
    |> next()
    |> mes("Explanation :")
    |> mes("Unlike other turtles on Turtle")
    |> mes("Island, this turtle stands on two")
    |> mes("legs and attacks passersby with")
    |> mes("the other two legs, wielding a")
    |> mes("big shuriken from its back.")
    |> next()
    |> mes("Interestingly, it creates a clone")
    |> mes("to do more damage when it")
    |> mes("encounters dangerous enemies.")
    |> mes("It does very powerful damage using")
    |> mes("its shuriken, but its nail attack")
    |> mes("is more threatening.")
    |> close()
  end
end
