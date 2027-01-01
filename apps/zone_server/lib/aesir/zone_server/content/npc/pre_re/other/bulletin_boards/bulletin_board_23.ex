defmodule Aesir.ZoneServer.Content.Npc.PreRe.Other.BulletinBoards.BulletinBoard23 do
  @moduledoc """
  Introduces the Toy Factory and its monsters.

  ## Credits

  - rAthena script contributors: Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `pre-re/other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :pre_renewal,
    spawn: [
      %{
        map: "xmas",
        x: 147,
        y: 311,
        dir: 5,
        sprite: 837,
        name: "Bulletin Board",
        scope: :pre_renewal,
        unique_name: "Bulletin Board#23"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Toy Factory]")
    |> mes("^6B1312Caution!^000000")
    |> mes("Toy Factory is consisting of 2 levels.")
    |> mes("This dungeon is not that difficult to venture for new adventurers,")
    |> mes("but there are 3 dangerous boss monsters spawn at certain time.")
    |> next()
    |> mes("[Toy Factory]")
    |> mes("In 1st level, you will encounter a boss monster, ^6B1312Angeling^000000.")
    |> mes("In 2nd level, you will encounter 2 dangrous boss monsters which are")
    |> mes(
      "^6B1312Stormy Knight^000000 and ^6B1312Hatii^000000. It is advised to be attentive while venturing."
    )
    |> mes(
      "For your reference, ^6B1312Myst Cases^000000, ^6B1312Cruisers^000000 and ^6B1312Cookies^000000 only appear in this dungeon."
    )
    |> close()
  end
end
