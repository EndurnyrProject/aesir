defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.GeographerYunoIn03 do
  @moduledoc """
  Describes the Geographer exhibit at the Monster Museum.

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
        y: 108,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#GEOGRAPHER"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes(" Scientific name : Geographer")
    |> mes(" Size : Medium")
    |> mes(" Attribute : Earth")
    |> next()
    |> mes("Explanation :")
    |> mes("An insectivore that looks like")
    |> mes("a sunflower. It uses the petal")
    |> mes("like tentacles around its")
    |> mes("mouth to attract and snare")
    |> mes("its prey.")
    |> next()
    |> mes("Unlike Mandragora, Geographer")
    |> mes("does not have a tube to")
    |> mes("store its prey. So it slowly")
    |> mes("eats it's prey, little by little.")
    |> next()
    |> mes("Although Geographer has small")
    |> mes("and short roots, the roots are")
    |> mes("tough and strong enough to")
    |> mes("bear the weight of the upper body.")
    |> next()
    |> mes("The namesake of this monster, a")
    |> mes("human geographer that was")
    |> mes("promptly eaten upon discovering")
    |> mes("this species of beast, will")
    |> mes("never be forgotten...")
    |> close()
  end
end
