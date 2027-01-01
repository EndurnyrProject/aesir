defmodule Aesir.ZoneServer.Content.Npc.Other.BulletinBoards.BulletinBoard13 do
  @moduledoc """
  Introduces Umbala and the Utan tribe.

  ## Credits

  - rAthena script contributors: MasterOfMuppets, Nexon, Kayla, Silent, L0ne_W0lf, Masao, Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "umbala",
        x: 137,
        y: 94,
        dir: 5,
        sprite: 837,
        name: "Bulletin Board",
        scope: :shared,
        unique_name: "Bulletin Board#13"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Umbala: The Utan Village]")
    |> mes("Welcome to Umbala,")
    |> mes("the village of the Utan tribe.")
    |> next()
    |> mes("[Umbala: The Utan Village]")
    |> mes("Umbala, as well as the Utan tribe")
    |> mes("which speak their own unique")
    |> mes("language, was recently discovered")
    |> mes("by a few intrepid adventurers.")
    |> next()
    |> mes("[Umbala: The Utan Village]")
    |> mes("Scholars believe that Umbala may be")
    |> mes("the border between our world")
    |> mes("and another realm. They believe the")
    |> mes("junction between the worlds might")
    |> mes("be the Yggdrasil tree to the North.")
    |> next()
    |> mes("[Umbala: The Utan Village]")
    |> mes("Points of interest include the")
    |> mes("Chief's House, the Shaman's House,")
    |> mes("and the Bungee Jump Area. Thousands")
    |> mes("of tourists visit the Bungee Jump")
    |> mes("Area to test their courage.")
    |> next()
    |> mes("[Umbala: The Utan Village]")
    |> mes("From Umbala, head South to go to")
    |> mes("^D91B73Comodo^000000. Please enjoy your")
    |> mes("stay here in Umbala.")
    |> close()
  end
end
