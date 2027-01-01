defmodule Aesir.ZoneServer.Content.Npc.PreRe.Other.BulletinBoards.BulletinBoard21 do
  @moduledoc """
  Warns visitors about monsters in Geffen Dungeon.

  ## Credits

  - rAthena script contributors: Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `pre-re/other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :pre_renewal,
    spawn: [
      %{
        map: "gef_tower",
        x: 55,
        y: 142,
        dir: 5,
        sprite: 837,
        name: "Bulletin Board",
        scope: :pre_renewal,
        unique_name: "Bulletin Board#21"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Geffen Dungeon]")
    |> mes("^6B1312Caution!^000000")
    |> mes("Geffen dungeon is consisted of 3 levels")
    |> mes("is too difficult for new adventurers to venture.")
    |> mes("As main monsters constantly appear,")
    |> mes(
      "there are ^6B1312Hunter Flies^000000, ^6B1312Nightmares^000000 and ^6B1312Jakks^000000."
    )
    |> mes("Nightmares and Jakks only appear in this dungeon.")
    |> next()
    |> mes("[Geffen Dungeon]")
    |> mes("On the 2nd level of this dungeon,")
    |> mes("^6B1312Ogretooth^000000, the creature of a doomed sword and ^6B1312Dracula^000000,")
    |> mes("the boss monster appear without warning.")
    |> mes(
      "On the 3rd level, ^6B1312Doppelganger^000000 one of the strongest boss monster appears at certain time."
    )
    |> close()
  end
end
