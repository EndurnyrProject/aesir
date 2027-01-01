defmodule Aesir.ZoneServer.Content.Npc.PreRe.Other.BulletinBoards.BulletinBoard24 do
  @moduledoc """
  Warns adventurers about the dangers of Nogg Road.

  ## Credits

  - rAthena script contributors: Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `pre-re/other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :pre_renewal,
    spawn: [
      %{
        map: "yuno_fild03",
        x: 37,
        y: 143,
        dir: 5,
        sprite: 837,
        name: "Bulletin Board",
        scope: :pre_renewal,
        unique_name: "Bulletin Board#24"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[The Magma Dungeon, Nogg Road]")
    |> mes("^6B1312Caution!^000000")
    |> mes("Nogg Road is filled with very dangerous creatures.")
    |> mes("It is limited to enter only to well-experienced adventurers.")
    |> next()
    |> mes("[The Magma Dungeon, Nogg Road]")
    |> mes("Main Monsters of this dungeon is")
    |> mes("^6B1312Kahos^000000 and ^6B1312Nightmare Terrors^000000.")
    |> mes("Please be attentive.")
    |> close()
  end
end
