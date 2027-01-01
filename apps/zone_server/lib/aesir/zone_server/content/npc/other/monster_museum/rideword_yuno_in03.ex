defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.RidewordYunoIn03 do
  @moduledoc """
  Describes the Ride Word exhibit at the Monster Museum.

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
        x: 28,
        y: 122,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#RIDEWORD"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes(" Scientific name : Ride Word")
    |> mes(" Size : Small")
    |> mes(" Attribute : Neutral")
    |> next()
    |> mes("Explanation :")
    |> mes("It's a cursed magic book with")
    |> mes("sharp teeth. It exists to attack any living thing nearby.")
    |> close()
  end
end
