defmodule Aesir.ZoneServer.Content.Npc.PreRe.Other.BulletinBoards.BulletinBoard19 do
  @moduledoc """
  Warns adventurers about the Clock Tower’s eight levels.

  ## Credits

  - rAthena script contributors: Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `pre-re/other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :pre_renewal,
    spawn: [
      %{
        map: "aldebaran",
        x: 136,
        y: 133,
        dir: 5,
        sprite: 837,
        name: "Bulletin Board",
        scope: :pre_renewal,
        unique_name: "Bulletin Board#19"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Clock Tower]")
    |> mes("^6B1312Caution!^000000")
    |> mes("Only well-experienced adventurers")
    |> mes("should consider entering the Clock")
    |> mes("Tower. There are a total of 8")
    |> mes("levels: 4 beneath the ground and 4 above the earth.")
    |> next()
    |> mes("[Clock Tower]")
    |> mes("The main monsters of the Clock")
    |> mes("Tower are Clocks, Alarms and")
    |> mes("Bathories. Beware of the Clock")
    |> mes("Tower Keepers on patrol.")
    |> next()
    |> mes("[Clock Tower]")
    |> mes("The paths in the Clock Tower are")
    |> mes("winding and complicated, so please")
    |> mes("be careful and avoid getting")
    |> mes("lost.")
    |> close()
  end
end
