defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.WanderMan do
  @moduledoc """
  Describes the Wanderer exhibit at the Monster Museum.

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
        x: 20,
        y: 96,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#WANDER_MAN"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes(" Scientific name : Wanderer")
    |> mes(" Size : Medium")
    |> mes(" Attribute : Wind")
    |> next()
    |> mes("Explanation :")
    |> mes("Undead warrior who came back to")
    |> mes("life through a curse. Considering")
    |> mes("its technical fencing skill, he")
    |> mes("must have been a very honorable")
    |> mes("warrior as a living human.")
    |> next()
    |> mes("Wanderer can move amazingly fast")
    |> mes("and can slay enemies with a single")
    |> mes("stroke of its sword.")
    |> close()
  end
end
