defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.DeviaceYunoIn03 do
  @moduledoc """
  Describes the Deviace exhibit at the Monster Museum.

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
        y: 21,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#DEVIACE"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes("Scientific name : Deviace")
    |> mes("Size : Medium")
    |> mes("Attribute : Water")
    |> next()
    |> mes("Explanation :")
    |> mes("This monster dwells under the deep")
    |> mes("sea and has a round body with a")
    |> mes("acetabulum on its dorsal side.")
    |> mes("Although its sharp teeth are")
    |> mes("intimidating, it has a very mellow")
    |> mes("character.")
    |> next()
    |> mes("Therefore, it never initiates")
    |> mes("attack on an undersea traveler")
    |> mes("unless it's attacked first.")
    |> mes("However, once it becomes upset, it")
    |> mes("uses high level magic skills. So")
    |> mes("it's better to be careful with this monster.")
    |> close()
  end
end
