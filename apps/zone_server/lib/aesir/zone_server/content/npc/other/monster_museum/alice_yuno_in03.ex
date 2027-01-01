defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.AliceYunoIn03 do
  @moduledoc """
  Describes the Alice exhibit at the Monster Museum.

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
        x: 12,
        y: 39,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#ALICE"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes(" Scientific name : Alice ")
    |> mes(" Size : Medium")
    |> mes(" Attribute : Neutral")
    |> next()
    |> mes("Explanation :")
    |> mes("Alice is a robot made to assist as")
    |> mes("a castle housemaid. They've been")
    |> mes("known to remain and automatically")
    |> mes("do their tasks long after the")
    |> mes("castle has been abandoned.")
    |> next()
    |> mes("Without any discernable power")
    |> mes("source, how it moves and operates")
    |> mes("is still a scientific mystery.")
    |> close()
  end
end
