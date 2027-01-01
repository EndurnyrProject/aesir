defmodule Aesir.ZoneServer.Content.Npc.PreRe.Other.BulletinBoards.BulletinBoard27 do
  @moduledoc """
  Describes the Pyramids and warns visitors about Amon Ra.

  ## Credits

  - rAthena script contributors: Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `pre-re/other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :pre_renewal,
    spawn: [
      %{
        map: "moc_ruins",
        x: 61,
        y: 164,
        dir: 5,
        sprite: 837,
        name: "Bulletin Board",
        scope: :pre_renewal,
        unique_name: "Bulletin Board#27"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Pyramids]")
    |> mes("^6B1312Caution!^000000")
    |> mes(
      "Pyramids is consisting of total 7 levels as 4 levels on the earth and the rest under the ground."
    )
    |> mes(
      "First few levels are suited for new adventurers to venture, but as deeper you go down, you will encounter stronger monsters."
    )
    |> next()
    |> mes("[Pyramids]")
    |> mes(
      "In first level, there is the thief guild where people can change their jobs into Thief."
    )
    |> mes(
      "In the 4:th level, a boss monster called ^6B1312Osiris^000000 appears at certain time."
    )
    |> mes("In the 3:d basement, ^6B1312Amon Ra^000000 appears at certain time.")
    |> close()
  end
end
