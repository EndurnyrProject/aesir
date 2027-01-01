defmodule Aesir.ZoneServer.Content.Npc.PreRe.Other.BulletinBoards.BulletinBoard10 do
  @moduledoc """
  Describes the Coal Mine and warns about swarms on its third level.

  ## Credits

  - rAthena script contributors: Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `pre-re/other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :pre_renewal,
    spawn: [
      %{
        map: "mjolnir_02",
        x: 76,
        y: 362,
        dir: 5,
        sprite: 837,
        name: "Bulletin Board",
        scope: :pre_renewal,
        unique_name: "Bulletin Board#10"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Coal Mine]")
    |> mes("^6B1312Caution!^000000")
    |> mes(
      "The Coal Mine consists of a total of 3 levels. This dungeon is suited to both new and experienced adventurers, depending on the dungeon level."
    )
    |> next()
    |> mes("[Coal Mine]")
    |> mes(
      "In the third level, monsters tend to attack adventurers in swarms, so avoid being surrounded. Since this area is a mine, many Ores can be found within the depths of this dungeon."
    )
    |> close()
  end
end
