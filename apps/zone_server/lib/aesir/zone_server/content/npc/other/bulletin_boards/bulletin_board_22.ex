defmodule Aesir.ZoneServer.Content.Npc.Other.BulletinBoards.BulletinBoard22 do
  @moduledoc """
  Introduces Lutie and warns visitors about the Toy Factory bosses.

  ## Credits

  - rAthena script contributors: MasterOfMuppets, Nexon, Kayla, Silent, L0ne_W0lf, Masao, Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "xmas_fild01",
        x: 75,
        y: 80,
        dir: 5,
        sprite: 837,
        name: "Bulletin Board",
        scope: :shared,
        unique_name: "Bulletin Board#22"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Winter Town, Lutie]")
    |> mes("Welcome to Lutie, the town of snowfall.")
    |> mes("Manufacturing toys in the toy factory is the main")
    |> mes("business of this town.")
    |> next()
    |> mes("[Winter Town, Lutie]")
    |> mes("You can access to the toy factory dungeon")
    |> mes("at the north of Lutie.")
    |> mes("Please remember to visit Lutie in Christmas season.")
    |> mes("There are various event held with joy.")
    |> mes(
      "Please beware of ^6B1312Stormy Knight^000000 and ^6B1312Hatii^000000 the boss monsters of the toy factory dungeon."
    )
    |> close()
  end
end
