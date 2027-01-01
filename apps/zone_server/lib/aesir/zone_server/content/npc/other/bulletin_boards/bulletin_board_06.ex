defmodule Aesir.ZoneServer.Content.Npc.Other.BulletinBoards.BulletinBoard06 do
  @moduledoc """
  Welcomes visitors to Payon and points out local landmarks.

  ## Credits

  - rAthena script contributors: MasterOfMuppets, Nexon, Kayla, Silent, L0ne_W0lf, Masao, Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "payon",
        x: 178,
        y: 108,
        dir: 5,
        sprite: 837,
        name: "Bulletin Board",
        scope: :shared,
        unique_name: "Bulletin Board#06"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Payon: The Mountain City]")
    |> mes(
      "Welcome to Payon, the mountain city. Payon has recently been renovated, so we hope you enjoy the clean, nice streets and buildings."
    )
    |> next()
    |> mes("[Payon: The Mountain City]")
    |> mes(
      "Payon is famous for being a city of archery. For a long time, its citizens have made their living by hunting with bows and arrows. Bow crafting and training have also been developed here in Payon"
    )
    |> next()
    |> mes("[Payon: The Mountain City]")
    |> mes(
      "Payon has various armor and weapons, especially for the Archer class. If you wish to become an Archer, it would be best to become familiar with this city."
    )
    |> next()
    |> mes("[Payon: The Mountain City]")
    |> mes(
      "Payon Palace is located in the center of the city. The Archer Village is located in the Northern part of Payon. There, people can change their jobs to Archer."
    )
    |> next()
    |> mes("[Payon: The Mountain City]")
    |> mes(
      "Near the Archer Village, you can find the ^2F0400Payon Cave^000000 where Undead monsters reside."
    )
    |> next()
    |> mes("[Payon: The Mountain City]")
    |> mes(
      "From Payon, ^123972Alberta^000000 is located to the Southeast, and ^866C4BMorocc^000000 is to the West. ^5E5C69Izlude^000000 and ^6D6FE0Prontera^000000 are North of Payon."
    )
    |> mes("Enjoy your travels.")
    |> close()
  end
end
