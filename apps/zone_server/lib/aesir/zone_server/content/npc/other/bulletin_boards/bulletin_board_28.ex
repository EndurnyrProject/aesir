defmodule Aesir.ZoneServer.Content.Npc.Other.BulletinBoards.BulletinBoard28 do
  @moduledoc """
  Advises adventurers preparing to explore Glast Heim.

  ## Credits

  - rAthena script contributors: MasterOfMuppets, Nexon, Kayla, Silent, L0ne_W0lf, Masao, Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "glast_01",
        x: 369,
        y: 308,
        dir: 5,
        sprite: 837,
        name: "Bulletin Board",
        scope: :shared,
        unique_name: "Bulletin Board#28"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Glast Heim]")
    |> mes("Glast Heim is an enormous dungeon with countless levels.")
    |> mes("This dungeon is definitely not for new or experienced adventurers")
    |> mes("but for dungeon experts.")
    |> next()
    |> mes("[Glast Heim]")
    |> mes("There are many fearsome monsters such as ^6B1312Dark Lord^000000,")
    |> mes(
      "^6B1312Owl Baron^000000, ^6B1312Owl Duke^000000, ^6B1312Dark Illusion^000000, ^6B1312Bloody Knight^000000, ^6B1312Abysmal Knight^000000, ^6B1312Chimera^000000 and various types of doomed swords."
    )
    |> next()
    |> mes("[Glast Heim]")
    |> mes("However, more difficult the expedition is, greater the reward is.")
    |> mes("Therefore, this dungeon is pretty popular among dungeon experts.")
    |> mes("Enjoy your dungeon expedition.")
    |> close()
  end
end
