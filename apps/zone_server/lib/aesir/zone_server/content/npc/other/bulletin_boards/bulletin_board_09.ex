defmodule Aesir.ZoneServer.Content.Npc.Other.BulletinBoards.BulletinBoard09 do
  @moduledoc """
  Introduces Prontera and its services to new adventurers.

  ## Credits

  - rAthena script contributors: MasterOfMuppets, Nexon, Kayla, Silent, L0ne_W0lf, Masao, Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "prontera",
        x: 148,
        y: 49,
        dir: 5,
        sprite: 837,
        name: "Bulletin Board",
        scope: :shared,
        unique_name: "Bulletin Board#09"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Prontera: Capital of the]")
    |> mes("[Rune-Midgarts Kingdom]")
    |> mes("Welcome to Prontera, the capital city of Rune-Midgard.")
    |> next()
    |> mes("[Prontera: Capital of the]")
    |> mes("[Rune-Midgarts Kingdom]")
    |> mes(
      "Prontera is located in the center of the Rune-Midgard continent and is very well-known as a city of flourishing commerce."
    )
    |> next()
    |> mes("[Prontera: Capital of the]")
    |> mes("[Rune-Midgarts Kingdom]")
    |> mes(
      "In this city, you can fint the Sanctuary, where people can change their jobs to Acolyte and Priest."
    )
    |> next()
    |> mes("[Prontera: Capital of the]")
    |> mes("[Rune-Midgarts Kingdom]")
    |> mes("You can also find the Castle, where people can change their jobs to Crusader.")
    |> next()
    |> mes("[Prontera: Capital of the]")
    |> mes("[Rune-Midgarts Kingdom]")
    |> mes(
      "Please feel free to explore the streets of Prontera, as there are various tourist attractions within the city."
    )
    |> next()
    |> mes("[Prontera: Capital of the]")
    |> mes("[Rune-Midgarts Kingdom]")
    |> mes(
      "When you need to upgrade your weapons and armors, please visit the building in the 5 o'clock direction from the fountain in the center of Prontera."
    )
    |> next()
    |> mes("[Prontera: Capital of the]")
    |> mes("[Rune-Midgarts Kingdom]")
    |> mes(
      "From Prontera, ^5E5C69Izlude^000000 is located to the Southeast, ^1F3A11Payon^000000 to the far South, ^683C1FGeffen^000000 to the far West and ^2D3832Al De Baran^000000 to the far North."
    )
    |> mes("Enjoy your time in Prontera.")
    |> close()
  end
end
