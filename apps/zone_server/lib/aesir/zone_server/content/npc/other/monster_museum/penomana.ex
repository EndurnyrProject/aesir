defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.Penomana do
  @moduledoc """
  Describes the Penomena exhibit at the Monster Museum.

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
        x: 38,
        y: 39,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#PENOMANA"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes("Scientific name : Penomena")
    |> mes("Size : Medium")
    |> mes("Attribute : Poison")
    |> next()
    |> mes("Explanation :")
    |> mes("This monster dwells inside the")
    |> mes("deepest part of caves where there")
    |> mes("is enough moisture to keep it from")
    |> mes("getting dried up.")
    |> next()
    |> mes("Unlike Hydra, a similar looking")
    |> mes("creature, it can move itself")
    |> mes("towards its enemy using many")
    |> mes("small appendixes on its acetabulum.")
    |> next()
    |> mes("The long, thin tentacles on the")
    |> mes("body shoot deadly poison which is")
    |> mes("enough to kill its enemy at once.")
    |> close()
  end
end
