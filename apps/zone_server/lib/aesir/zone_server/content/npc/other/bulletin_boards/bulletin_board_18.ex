defmodule Aesir.ZoneServer.Content.Npc.Other.BulletinBoards.BulletinBoard18 do
  @moduledoc """
  Describes Al De Baran and the roads out of town.

  ## Credits

  - rAthena script contributors: MasterOfMuppets, Nexon, Kayla, Silent, L0ne_W0lf, Masao, Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "aldebaran",
        x: 145,
        y: 105,
        dir: 5,
        sprite: 837,
        name: "Bulletin Board",
        scope: :shared,
        unique_name: "Bulletin Board#18"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Al De Baran: The Border City]")
    |> mes("Welcome to Al De Baran, the border")
    |> mes("city of the Rune-Midgarts Kingdom.")
    |> mes("Al De Baran's beautiful canals and")
    |> mes("majestic Clock Tower are a source")
    |> mes("of pride for its citizens.")
    |> next()
    |> mes("[Al De Baran: The Border City]")
    |> mes("Adventurers can explore the Clock")
    |> mes("Tower located in the city's center.")
    |> mes("Other notable places are the Kafra")
    |> mes("Corporation Headquarters, and the")
    |> mes("Alchemist Guild which provides the")
    |> mes("Alchemist job change.")
    |> next()
    |> mes("[Al De Baran: The Border City]")
    |> mes("There is a fully trained Santa")
    |> mes("Claus somewhere in Al De Baran who")
    |> mes("can send you to the magical town of")
    |> mes("^1D2585Lutie^000000. If you're interested in")
    |> mes("seeing it for yourself, you must")
    |> mes("seek Santa Claus.")
    |> next()
    |> mes("[Al De Baran: The Border City]")
    |> mes("From this city, ^60D5FDJuno^000000 is located to")
    |> mes("the North, and ^6D6FE0Prontera^000000 is located")
    |> mes("to the South.")
    |> close()
  end
end
