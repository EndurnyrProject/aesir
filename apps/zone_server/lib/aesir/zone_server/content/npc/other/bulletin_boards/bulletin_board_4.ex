defmodule Aesir.ZoneServer.Content.Npc.Other.BulletinBoards.BulletinBoard4 do
  @moduledoc """
  Advises visitors to Byalan Island on dungeon difficulty and elemental weapons.

  ## Credits

  - rAthena script contributors: MasterOfMuppets, Nexon, Kayla, Silent, L0ne_W0lf, Masao, Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "izlu2dun",
        x: 104,
        y: 92,
        dir: 5,
        sprite: 837,
        name: "Bulletin Board",
        scope: :shared,
        unique_name: "Bulletin Board#4"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Byalan Island]")
    |> mes("^6B1312Caution!^000000")
    |> mes(
      "The Izlude dungeon is comprised of 5 levels. The first few levels are suited for newer adventurers."
    )
    |> next()
    |> mes("[Byalan Island]")
    |> mes(
      "As you venture deeper into the Byalan dungeon, you will encounter stronger, more powerful monsters."
    )
    |> next()
    |> mes("[Byalan Island]")
    |> mes(
      "With a few exceptions, most of the monsters in this dungeon are of the Water attribute. Therefore, a Wind attribute weapon will help you greatly"
    )
    |> close()
  end
end
