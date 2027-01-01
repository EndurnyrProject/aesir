defmodule Aesir.ZoneServer.Content.Npc.Other.BulletinBoards.BulletinBoard17 do
  @moduledoc """
  Introduces the floating city of Juno and its surroundings.

  ## Credits

  - rAthena script contributors: MasterOfMuppets, Nexon, Kayla, Silent, L0ne_W0lf, Masao, Euphy, Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/bulletin_boards.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "yuno",
        x: 154,
        y: 112,
        dir: 5,
        sprite: 837,
        name: "Bulletin Board",
        scope: :shared,
        unique_name: "Bulletin Board#17"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Juno: Capital of]")
    |> mes("[The Schwarzwald Republic]")
    |> mes("Welcome to Juno, the City of Sages.")
    |> mes("Juno is kept aloft in the air by")
    |> mes("the power of the Ymir Heart")
    |> mes("Pieces")
    |> next()
    |> mes("[Juno: Capital of]")
    |> mes("[The Schwarzwald Republic]")
    |> mes("Those interested in becoming Sages")
    |> mes("should visit the Sage Castle for")
    |> mes("more information on the Sage job")
    |> mes("and its requirements.")
    |> next()
    |> mes("[Juno: Capital of]")
    |> mes("[The Schwarzwald Republic]")
    |> mes("Other notable places include the")
    |> mes("Monster Museum, Magic Academy")
    |> mes("and the Juno Library.")
    |> next()
    |> mes("[Juno: Capital of]")
    |> mes("[The Schwarzwald Republic]")
    |> mes("Somewhere around Juno, there is")
    |> mes("information regarding secret access")
    |> mes("to the world where adventurers may")
    |> mes("be reborn with newfound strength.")
    |> next()
    |> mes("[Juno: Capital of]")
    |> mes("[The Schwarzwald Republic]")
    |> mes("To the Southeast of Juno lies ^6B1312Nogg")
    |> mes("^6B1312Road^000000, the Magma Dungeon. Nogg Road")
    |> mes("is infamous for its aggressive")
    |> mes("creatures, so be careful")
    |> next()
    |> mes("[Juno: Capital of]")
    |> mes("[The Schwarzwald Republic]")
    |> mes("From Juno, ^2D3832Al De Baran^000000, a city of")
    |> mes("the Rune-Midgarts Kingdom, is")
    |> mes("located to the South.")
    |> close()
  end
end
