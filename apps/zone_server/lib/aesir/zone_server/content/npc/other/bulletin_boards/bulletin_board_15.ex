defmodule Aesir.ZoneServer.Content.Npc.Other.BulletinBoards.BulletinBoard15 do
  @moduledoc """
  Warns travelers approaching Goblin Village.

  ## Credits

  - rAthena script contributors: MasterOfMuppets, Nexon, Kayla, Silent, L0ne_W0lf, Masao, Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "gef_fild10",
        x: 109,
        y: 23,
        dir: 5,
        sprite: 836,
        name: "Bulletin Board",
        scope: :shared,
        unique_name: "Bulletin Board#15"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Goblin Village]")
    |> mes("^6B1312Caution!^000000")
    |> mes("You're heading to the Goblin Village.")
    |> mes("Please be aware this village is filled with many goblins.")
    |> close()
  end
end
