defmodule Aesir.ZoneServer.Content.Npc.Other.BulletinBoards.BulletinBoard12 do
  @moduledoc """
  Introduces the beach town of Comodo and its ancient relics.

  ## Credits

  - rAthena script contributors: MasterOfMuppets, Nexon, Kayla, Silent, L0ne_W0lf, Masao, Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "comodo",
        x: 210,
        y: 148,
        dir: 5,
        sprite: 837,
        name: "Bulletin Board",
        scope: :shared,
        unique_name: "Bulletin Board#12"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Comodo: The Beach City]")
    |> mes("Welcome! This town of Comodo is")
    |> mes("surrounded by many ancient relics")
    |> mes("from a forgotten era.")
    |> next()
    |> mes("[Comodo: The Beach City]")
    |> mes("Only in Comodo can you find the")
    |> mes("Dancer Guild and Bard Guild which")
    |> mes("provide the opportunity for")
    |> mes("adventurers to change their jobs to")
    |> mes("Dancers and Bards.")
    |> next()
    |> mes("[Comodo: The Beach City]")
    |> mes("You can also visit the Casino,")
    |> mes("which is a popular as a tourist")
    |> mes("attraction and place to lounge")
    |> next()
    |> mes("[Comodo: The Beach City]")
    |> mes("You can buy Berserk Potions, a")
    |> mes("special product of Comodo, from the")
    |> mes("Tool Dealers in the area.")
    |> next()
    |> mes("[Comodo: The Beach City]")
    |> mes("There are 3 caves around Comodo")
    |> mes("that are inhabited by many")
    |> mes("different monsters. If you enter")
    |> mes("these areas, please be extremely")
    |> mes("careful.")
    |> next()
    |> mes("[Comodo: The Beach City]")
    |> mes("From Comodo, you can travel to")
    |> mes("^866C4BMorocc^000000 through the East Cave")
    |> mes("and to ^7D2272Umbala^000000 through the North")
    |> mes("Cave.")
    |> next()
    |> mes("[Comodo: The Beach City]")
    |> mes("To the East, you can find ^BF2B0DParos")
    |> mes("^BF2B0DLighthouse^000000, where the Rogue Guild")
    |> mes("is located. Enjoy the Comodo night")
    |> mes("life~")
    |> close()
  end
end
