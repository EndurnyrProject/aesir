defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.MegalodonYunoIn03 do
  @moduledoc """
  Describes the Megalodon exhibit at the Monster Museum.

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
        x: 31,
        y: 122,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#MEGALODON"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes(" Scientific name : Megalodon")
    |> mes(" Size : Medium")
    |> mes(" Attribute : Undead")
    |> next()
    |> mes("Explanation :")
    |> mes("A skeleton fish that was brought")
    |> mes("back to life by a curse. Although")
    |> mes("It looks very threatening, it's")
    |> mes("benign and will not attack")
    |> mes("undersea travellers outright.")
    |> close()
  end
end
