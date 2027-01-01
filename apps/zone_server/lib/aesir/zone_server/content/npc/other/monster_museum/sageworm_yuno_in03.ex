defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.SagewormYunoIn03 do
  @moduledoc """
  Describes the Sage Worm exhibit at the Monster Museum.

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
        y: 33,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#SAGEWORM"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes("Scientific name : Sage Worm")
    |> mes("Size : Small")
    |> mes("Attribute : Neutral")
    |> next()
    |> mes("Explanation :")
    |> mes("A strange beast with the head of")
    |> mes("an old scholar and the tail of a")
    |> mes("worm. Although it is physically")
    |> mes("weak, it has the intelligence")
    |> mes("to support its comrades with")
    |> mes("magic skills.")
    |> next()
    |> mes("As its scholarly appearance")
    |> mes("indicates, it's usually seen near books or book shelves.")
    |> close()
  end
end
