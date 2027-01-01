defmodule Aesir.ZoneServer.Content.Npc.PreRe.Other.BulletinBoards.BulletinBoard3 do
  @moduledoc """
  Offers advice on fighting the monsters of Orc Dungeon.

  ## Credits

  - rAthena script contributors: Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `pre-re/other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :pre_renewal,
    spawn: [
      %{
        map: "gef_fild10",
        x: 69,
        y: 340,
        dir: 5,
        sprite: 837,
        name: "Bulletin Board",
        scope: :pre_renewal,
        unique_name: "Bulletin Board#3"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Orc Dungeon]")
    |> mes("^6B1312Caution!^000000")
    |> mes(
      "The Orc Dungeon is comprised of 2 levels. Although not very strong individually, the monsters here attack in groups. Be careful."
    )
    |> next()
    |> mes("[Orc Dungeon]")
    |> mes(
      "Only in this dungeon will you be able to encounter Orc Skeletons, Zenorcs and Orc Zombies."
    )
    |> next()
    |> mes("[Orc Dungeon]")
    |> mes(
      "Holy attribute weapons will greatly aid you in this place, since most of the monsters in this dungeon are Undead."
    )
    |> next()
    |> mes("[Orc Dungeon]")
    |> mes(
      "If you don't have a Holy Weapon and you're teamed with a Priest, the Priest's Aspersio spell would be of tremendous help."
    )
    |> close()
  end
end
