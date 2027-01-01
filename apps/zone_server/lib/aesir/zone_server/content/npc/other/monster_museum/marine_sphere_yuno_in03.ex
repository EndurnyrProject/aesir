defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.MarineSphereYunoIn03 do
  @moduledoc """
  Describes the Marine Sphere exhibit at the Monster Museum.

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
        x: 46,
        y: 101,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#MARINE_SPHERE"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes(" Scientific name : Marine Sphere")
    |> mes(" Size : Small")
    |> mes(" Attribute : Water")
    |> next()
    |> mes("Explanation :")
    |> mes("A strange creature that wanders")
    |> mes("in the deep oceans. It explodes")
    |> mes("with great power when it's")
    |> mes("touched, earning it the name")
    |> mes("'The Sea Bomb.'")
    |> next()
    |> mes("If there is a Marine Sphere")
    |> mes("caught in the explosion of")
    |> mes("another, a trigger explosion")
    |> mes("will result, and can lead to")
    |> mes("a dangerous chain reaction.")
    |> close()
  end
end
