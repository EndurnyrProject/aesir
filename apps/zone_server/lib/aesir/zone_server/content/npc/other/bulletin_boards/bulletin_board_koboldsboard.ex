defmodule Aesir.ZoneServer.Content.Npc.Other.BulletinBoards.BulletinBoardKoboldsboard do
  @moduledoc """
  Warns travelers approaching Kobold Village.

  ## Credits

  - rAthena script contributors: MasterOfMuppets, Nexon, Kayla, Silent, L0ne_W0lf, Masao, Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "gef_fild13",
        x: 29,
        y: 206,
        dir: 5,
        sprite: 836,
        name: "Bulletin Board",
        scope: :shared,
        unique_name: "KoboldsBoard"
      },
      %{
        map: "gef_fild08",
        x: 211,
        y: 24,
        dir: 5,
        sprite: 836,
        name: "Bulletin Board",
        scope: :shared,
        unique_name: "Bulletin Board#kb1"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Kobold Village]")
    |> mes("^6B1312Caution!^000000")
    |> mes("You're heading to the Kobold Village.")
    |> mes("Please be aware this village is filled with many kobolds.")
    |> close()
  end
end
