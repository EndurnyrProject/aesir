defmodule Aesir.ZoneServer.Content.Npc.Other.BulletinBoards.BulletinBoard07 do
  @moduledoc """
  Introduces Archer Village to aspiring Archers and Hunters.

  ## Credits

  - rAthena script contributors: MasterOfMuppets, Nexon, Kayla, Silent, L0ne_W0lf, Masao, Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "pay_arche",
        x: 79,
        y: 31,
        dir: 5,
        sprite: 837,
        name: "Bulletin Board",
        scope: :shared,
        unique_name: "Bulletin Board#07"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Archer Village]")
    |> mes("Welcome to the Payon Archer Village where Novices can change their jobs to Archer.")
    |> next()
    |> mes("[Archer Village]")
    |> mes(
      "The Archer Village provides Bows and Tights that are available for purchase. These are necessities for new Archers and Hunters."
    )
    |> next()
    |> mes("[Archer Village]")
    |> mes(
      "If you wish to become an Archer, it is suggested to become familiar with this village. For aspiring Hunters, the Hunter Guild is located in a field that is East of Payon."
    )
    |> close()
  end
end
