defmodule Aesir.ZoneServer.Content.Npc.Other.BulletinBoards.BulletinBoardOrcsboard do
  @moduledoc """
  Warns travelers about Orc Village and its bosses.

  ## Credits

  - rAthena script contributors: MasterOfMuppets, Nexon, Kayla, Silent, L0ne_W0lf, Masao, Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "gef_fild09",
        x: 227,
        y: 29,
        dir: 4,
        sprite: 835,
        name: "Bulletin Board",
        scope: :shared,
        unique_name: "OrcsBoard"
      },
      %{
        map: "gef_fild13",
        x: 202,
        y: 31,
        dir: 5,
        sprite: 835,
        name: "Bulletin Board",
        scope: :shared,
        unique_name: "Bulletin Board#orc1"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Orc Village]")
    |> mes("^6B1312Caution!^000000")
    |> mes("Beyond this point")
    |> mes("lies the Orc Village.")
    |> next()
    |> mes("[Orc Village]")
    |> mes("Be aware that this village is")
    |> mes("teeming with dangerous Orcs, namely")
    |> mes("Orc Warriors, Orc Ladies and High")
    |> mes("Orcs. Two boss monsters, ^6B1312Orc Hero^000000")
    |> mes("and ^6B1312Orc Lord^000000 will also appear at certain times.")
    |> close()
  end
end
