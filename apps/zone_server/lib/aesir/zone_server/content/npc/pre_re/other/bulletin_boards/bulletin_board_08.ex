defmodule Aesir.ZoneServer.Content.Npc.PreRe.Other.BulletinBoards.BulletinBoard08 do
  @moduledoc """
  Warns adventurers about the monsters in Payon Cave.

  ## Credits

  - rAthena script contributors: Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `pre-re/other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :pre_renewal,
    spawn: [
      %{
        map: "pay_arche",
        x: 39,
        y: 134,
        dir: 5,
        sprite: 837,
        name: "Bulletin Board",
        scope: :pre_renewal,
        unique_name: "Bulletin Board#08"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Payon Cave]")
    |> mes("^6B1312Caution!^000000")
    |> mes(
      "Payon Cave consists of 5 levels full of Undead and Demon monsters. Beware of swarms of Hydra in the third and fourth levels."
    )
    |> next()
    |> mes("[Payon Cave]")
    |> mes(
      "In the fifth level, there is a pretty, yet dreadful boss monster known as ^6B1312Moonlight^000000 that spawns at certain times. Approach with extreme caution."
    )
    |> close()
  end
end
