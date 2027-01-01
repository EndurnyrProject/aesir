defmodule Aesir.ZoneServer.Content.Npc.Other.BulletinBoards.BulletinBoard25 do
  @moduledoc """
  Warns inexperienced adventurers about the dangers of Niflheim.

  ## Credits

  - rAthena script contributors: MasterOfMuppets, Nexon, Kayla, Silent, L0ne_W0lf, Masao, Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "niflheim",
        x: 200,
        y: 191,
        dir: 5,
        sprite: 837,
        name: "Bulletin Board",
        scope: :shared,
        unique_name: "Bulletin Board#25"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[City of the Dead, Niflheim]")
    |> mes("Welcome to Niflheim, the City of the Dead.")
    |> mes("Niflheim was known as the other world where")
    |> mes("you come after the death.")
    |> mes("However, recently people found out a secret path behind of a mysterious tree.")
    |> mes("So, you will find many other people travelling around this area.")
    |> next()
    |> mes("[City of the Dead, Niflheim]")
    |> mes("As a tourist attraction, The Witch's castle is suggested.")
    |> mes("Unlike normal towns, it is prohibited to save respawn point or")
    |> mes("warp point inside Niflheim. Also monsters spawn within the town as well.")
    |> next()
    |> mes("[City of the Dead, Niflheim]")
    |> mes("Especially, please be attentive with a boss monster")
    |> mes("called ^6B1312Lord of the Death^000000.")
    |> next()
    |> mes("[City of the Dead, Niflheim]")
    |> mes("When you go ahead west, you will arrive at ^6B1312Valley of Gyoll^000000")
    |> mes("where all the powerful and fearful monsters dwell upon.")
    |> mes("It is suggested to leave the area immediately in case of a new solo adventurer.")
    |> close()
  end
end
