defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.BlazzerYunoIn03 do
  @moduledoc """
  Describes the Blazzer exhibit at the Monster Museum.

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
        x: 24,
        y: 122,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#BLAZZER"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes(" Scientific name : Blazzer")
    |> mes(" Size : Medium")
    |> mes(" Attribute : Fire")
    |> next()
    |> mes("Explanation :")
    |> mes("This is a fire ball that has been")
    |> mes("seen near volcanic zones.")
    |> mes("Because of this monster's sudden")
    |> mes("appearance, Sages believe that")
    |> mes("volcanic activity may occur")
    |> mes("sooner or later near Juno.")
    |> next()
    |> mes("Blazzer blows out noxious gas")
    |> mes("which harm passersby. It is")
    |> mes("unknown whether or not these")
    |> mes("are attacks or the Blazzer's")
    |> mes("form of communication.")
    |> close()
  end
end
