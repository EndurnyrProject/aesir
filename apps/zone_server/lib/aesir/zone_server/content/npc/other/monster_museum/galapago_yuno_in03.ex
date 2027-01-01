defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.GalapagoYunoIn03 do
  @moduledoc """
  Describes the Galapago exhibit at the Monster Museum.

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
        x: 37,
        y: 44,
        dir: 3,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#GALAPAGO"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes("Scientific name : Galapago")
    |> mes("Size : Small")
    |> mes("Attribute : Earth")
    |> next()
    |> mes("Explanation :")
    |> mes("It's a kind of bird, but sadly, its body is too heavy to fly.")
    |> mes(
      "It's very sensitive to sunlight so it carries a water bottle and wears sunglasses all the time."
    )
    |> next()
    |> mes("Although gluttonous, it will")
    |> mes("always cooperate to attack")
    |> mes("prey, as well as predators.")
    |> mes("Otherwise, Galapago is a")
    |> mes("generally laid back monster.")
    |> close()
  end
end
