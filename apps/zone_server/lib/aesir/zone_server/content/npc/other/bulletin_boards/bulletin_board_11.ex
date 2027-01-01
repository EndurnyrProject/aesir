defmodule Aesir.ZoneServer.Content.Npc.Other.BulletinBoards.BulletinBoard11 do
  @moduledoc """
  Describes Morocc and the roads to the Assassin Guild and Prontera.

  ## Credits

  - rAthena script contributors: MasterOfMuppets, Nexon, Kayla, Silent, L0ne_W0lf, Masao, Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "morocc",
        x: 152,
        y: 110,
        dir: 5,
        sprite: 837,
        name: "Bulletin Board",
        scope: :shared,
        unique_name: "Bulletin Board#11"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Morocc: The Frontier Town]")
    |> mes(
      "Welcome to Morocc, the City of the Desert. Morocc was built on an oasis, so this town can accomodate its many visitors and travelers."
    )
    |> next()
    |> mes("[Morocc: The Frontier Town]")
    |> mes(
      "Morocc Castle lies in the center of this city. Please feel free to explore this town, and enjoy its unique atmosphere. However, watch your pockets and beware of Rogues and Thieves."
    )
    |> next()
    |> mes("[Morocc: The Frontier Town]")
    |> mes(
      "From Morocc, the ^660000Pyramid Dungeon^000000 can be found to the Northwest, and the ^660000Sphinx Dungeon^000000 can be found to the West. To the Southeast, you may find ^660000Ant Hell^000000."
    )
    |> next()
    |> mes("[Morocc: The Frontier Town]")
    |> mes(
      "The Assassin Guild is rumored to be located to the Southeast. When you head East from Morocc, and then North, you will arrive at ^3355FFProntera^000000."
    )
    |> close()
  end
end
