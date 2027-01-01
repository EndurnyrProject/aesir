defmodule Aesir.ZoneServer.Content.Npc.Other.BulletinBoards.BulletinBoard2 do
  @moduledoc """
  Introduces Geffen and gives directions to nearby landmarks.

  ## Credits

  - rAthena script contributors: MasterOfMuppets, Nexon, Kayla, Silent, L0ne_W0lf, Masao, Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "geffen",
        x: 124,
        y: 65,
        dir: 5,
        sprite: 837,
        name: "Bulletin Board",
        scope: :shared,
        unique_name: "Bulletin Board#2"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Geffen: The City of Magic]")
    |> mes(
      "Welcome to Geffen, the City of Magic. Geffen is well known for its various legends related to magic."
    )
    |> next()
    |> mes("[Geffen: The City of Magic]")
    |> mes(
      "Points of interest in the city include the Forge, where people can change their jobs to Blacksmith, the Magic Academy for aspiring mages, and the Geffen Tower for the Wizard job change."
    )
    |> next()
    |> mes("[Geffen: The City of Magic]")
    |> mes(
      "Underneath the Geffen Tower lies a dungeon in which dreadful monsters are rumored to appear."
    )
    |> next()
    |> mes("[Geffen: The City of Magic]")
    |> mes(
      "It is said that the lost city of Gefenia, a place of elven lore and legend, is hidden within the depths of this dungeon."
    )
    |> next()
    |> mes("[Geffen: The City of Magic]")
    |> mes(
      "From Geffen, the ^828E28Orc Village^000000 is located to the South, ^4C6055Glast Heim^000000 to the West, ^6D6FE0Prontera^000000 to the far East, and ^744B2DMt. Mjolnir^000000 to the North. Enjoy your stay here in Geffen."
    )
    |> close()
  end
end
