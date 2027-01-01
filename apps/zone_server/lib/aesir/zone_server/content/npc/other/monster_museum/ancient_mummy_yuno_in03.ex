defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.AncientMummyYunoIn03 do
  @moduledoc """
  Describes the Ancient Mummy exhibit at the Monster Museum.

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
        x: 39,
        y: 122,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#ANCIENT_MUMMY"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes(" Scientific name : Ancient Mummy")
    |> mes(" Size : Medium")
    |> mes(" Attribute : Undead")
    |> next()
    |> mes("Explanation :")
    |> mes("A mummy cursed with eternal life.")
    |> mes("Although wrapped in decaying")
    |> mes("bandages, Ancient Mummy also")
    |> mes("wears a splendid hair ornament")
    |> mes("adorned with a snake.")
    |> next()
    |> mes("This kind of head ornament")
    |> mes("indicates that the Ancient")
    |> mes("Mummy was a person of high rank")
    |> mes("while he was still alive.")
    |> next()
    |> mes("Since Ancient Mummy has")
    |> mes("been wandering the underworld")
    |> mes("for a long time, it does not have")
    |> mes("any consciousness and will")
    |> mes("attack any living thing nearby.")
    |> close()
  end
end
