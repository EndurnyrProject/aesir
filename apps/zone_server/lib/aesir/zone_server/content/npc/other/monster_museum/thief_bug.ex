defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.ThiefBug do
  @moduledoc """
  Describes the Thief Bug exhibit at the Monster Museum.

  ## Credits

  - Original from rAthena by Muad_Dib (The Prometheus Project) and L0ne_W0lf
  - Contributors: Lance, Haplo, Samuray22, Dr.Evil and Paradox924X

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/monster_museum.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "yuno_in03",
        x: 18,
        y: 104,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#THIEF_BUG__"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes(" Scientific name : Thief Bug")
    |> mes(" ^FFFFFFScientific name :^000000 (Male)")
    |> mes(" Size : Medium")
    |> mes(" Attribute : Shadow")
    |> next()
    |> mes("Explanation :")
    |> mes("Although it has a big blue body,")
    |> mes("it's also fast and voracious, just like other Thief Bugs.")
    |> next()
    |> mes(
      "However, it is stronger than other Thief Bugs because it's designated to protect the females and babies from danger."
    )
    |> close()
  end
end
