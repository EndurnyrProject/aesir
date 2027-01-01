defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.DragonTailYunoIn03 do
  @moduledoc """
  Describes the Dragon Tail exhibit at the Monster Museum.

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
        y: 116,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#DRAGON_TAIL"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes(" Scientific name : Dragon Tail")
    |> mes(" Size : Medium")
    |> mes(" Attribute : Wind")
    |> next()
    |> mes("Explanation :")
    |> mes("An insect which is considered as")
    |> mes("a Libelluidae, or Dragon Fly. It")
    |> mes("uses its strong tail to suck the")
    |> mes("blood out of an enemy, or to put")
    |> mes("the enemy to sleep by shooting")
    |> mes("a sleeping poison.")
    |> close()
  end
end
