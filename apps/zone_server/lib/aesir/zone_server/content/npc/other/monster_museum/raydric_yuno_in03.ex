defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.RaydricYunoIn03 do
  @moduledoc """
  Describes the Raydric exhibit at the Monster Museum.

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
        x: 19,
        y: 21,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#RAYDRIC"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes("Scientific name : Raydric")
    |> mes("Size : Large")
    |> mes("Attribute : Shadow")
    |> next()
    |> mes("Explanation :")
    |> mes("A suit of armor animated by the")
    |> mes("spirit of a castle guard. The")
    |> mes("spirit is bound to this armor by")
    |> mes("a powerful curse.")
    |> next()
    |> mes("Since Raydric used to be a castle")
    |> mes("guard, it possesses fast movements")
    |> mes("and powerful attack strength.")
    |> close()
  end
end
