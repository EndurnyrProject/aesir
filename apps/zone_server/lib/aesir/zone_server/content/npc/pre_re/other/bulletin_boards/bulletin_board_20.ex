defmodule Aesir.ZoneServer.Content.Npc.PreRe.Other.BulletinBoards.BulletinBoard20 do
  @moduledoc """
  Advises experienced adventurers entering the Sphinx.

  ## Credits

  - rAthena script contributors: Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `pre-re/other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :pre_renewal,
    spawn: [
      %{
        map: "moc_fild19",
        x: 107,
        y: 101,
        dir: 5,
        sprite: 837,
        name: "Bulletin Board",
        scope: :pre_renewal,
        unique_name: "Bulletin Board#20"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Sphinx]")
    |> mes("^6B1312Caution!^000000")
    |> mes("The Sphinx consists of 5 levels.")
    |> mes("This dungeon is suited for training")
    |> mes("well-experienced adventurers.")
    |> next()
    |> mes("[Sphinx]")
    |> mes("There are many aggressive monsters")
    |> mes("residing in the Sphinx, and it is")
    |> mes("advised to run away if you happen")
    |> mes("to be surrounded by them.")
    |> next()
    |> mes("[Sphinx]")
    |> mes("In the fifth level, the boss")
    |> mes("monster ^6B1312Pharaoh^000000 will appear at")
    |> mes("certain times. Exorcise with")
    |> mes("extreme prejudice.")
    |> close()
  end
end
