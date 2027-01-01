defmodule Aesir.ZoneServer.Content.Npc.PreRe.Other.BulletinBoards.BulletinBoard5 do
  @moduledoc """
  Introduces Izlude’s Swordsman Association, battle area and ferry routes.

  ## Credits

  - rAthena script contributors: Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `pre-re/other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :pre_renewal,
    spawn: [
      %{
        map: "izlude",
        x: 131,
        y: 116,
        dir: 4,
        sprite: 837,
        name: "Bulletin Board",
        scope: :pre_renewal,
        unique_name: "Bulletin Board#5"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Izlude: The Satellite City]")
    |> mes(
      "Welcome to Izlude, the satellite of Prontera. Izlude was built to support Prontera's defense and to accommodate its burgeoning population."
    )
    |> next()
    |> mes("[Izlude: The Satellite City]")
    |> mes(
      "Points of interest include the Swordsman Association building which allows adventurers to change their job to Swordsman, and the Battle Area that is North of Izlude."
    )
    |> next()
    |> mes("[Izlude: The Satellite City]")
    |> mes(
      "At the docks, you may take a ship and travel to ^123972Alberta^000000 or ^2F0400Byalan Island^000000."
    )
    |> next()
    |> mes("[Izlude: The Satellite City]")
    |> mes(
      "From Izlude, ^6D6FE0Prontera^000000 is located to the Northwest, and ^1F3A11Payon^000000 is located to the South."
    )
    |> mes("Enjoy your travels in the Rune-Midgarts Kingdom.")
    |> close()
  end
end
