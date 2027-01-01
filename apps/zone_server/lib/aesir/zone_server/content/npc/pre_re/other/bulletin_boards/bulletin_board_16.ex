defmodule Aesir.ZoneServer.Content.Npc.PreRe.Other.BulletinBoards.BulletinBoard16 do
  @moduledoc """
  Explains how to enter the Culvert and what to expect inside.

  ## Credits

  - rAthena script contributors: Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `pre-re/other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :pre_renewal,
    spawn: [
      %{
        map: "prt_fild05",
        x: 278,
        y: 220,
        dir: 5,
        sprite: 837,
        name: "Bulletin Board",
        scope: :pre_renewal,
        unique_name: "Bulletin Board#16"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Culvert]")
    |> mes("Culvert is comprised of a total of")
    |> mes("4 levels, and is a good training")
    |> mes("ground for new adventurers.")
    |> next()
    |> mes("[Culvert]")
    |> mes("In order to access the Culver, you")
    |> mes("must volunteer as a monster")
    |> mes("exterminator at the Prontera")
    |> mes("Chivalry. Remember that the")
    |> mes("monsters here may attack in")
    |> mes("swarms.")
    |> next()
    |> mes("[Culvert]")
    |> mes("In the fourth level of the Prontera")
    |> mes("Culvert, you may encounter the boss")
    |> mes("monster known as the ^6B1312Golden Thief")
    |> mes("^6B1312Bug^000000. New adventurers should")
    |> mes("exercise caution.")
    |> close()
  end
end
