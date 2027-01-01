defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.TriJointYunoIn03 do
  @moduledoc """
  Describes the Tri Joint exhibit at the Monster Museum.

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
        x: 18,
        y: 108,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#TRI_JOINT"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes(" Scientific name : Tri Joint")
    |> mes(" Size : Small")
    |> mes(" Attribute : Earth")
    |> next()
    |> mes("Explanation :")
    |> mes("Tri Joint is a prehistoric")
    |> mes("monster that is covered with")
    |> mes("a hard shell, and uses a feeler")
    |> mes("instead of eyes so that it can")
    |> mes("live in dark places.")
    |> next()
    |> mes(
      "Recently, since many Tri Joints have been discovered inside many caves, Sages are very excited to study them to learn more about the evolution of monsters in Midgard."
    )
    |> close()
  end
end
