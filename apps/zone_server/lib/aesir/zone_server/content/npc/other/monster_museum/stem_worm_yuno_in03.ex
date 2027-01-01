defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.StemWormYunoIn03 do
  @moduledoc """
  Describes the Stem Worm exhibit at the Monster Museum.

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
        x: 45,
        y: 116,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#STEM_WORM"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes(" Scientific name : Stem Worm")
    |> mes(" Size : Medium")
    |> mes(" Attribute : Wind")
    |> next()
    |> mes("Explanation :")
    |> mes("A mutated Worm Tail that has a")
    |> mes("round, brownish grey body with")
    |> mes("a small head. It is covered")
    |> mes("with scales and has a long")
    |> mes("stem-like tail which is used")
    |> mes("as a whip in attacks.")
    |> close()
  end
end
