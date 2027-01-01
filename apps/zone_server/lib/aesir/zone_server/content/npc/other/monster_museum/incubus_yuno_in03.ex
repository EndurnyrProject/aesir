defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.IncubusYunoIn03 do
  @moduledoc """
  Describes the Incubus exhibit at the Monster Museum.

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
        y: 120,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#INCUBUS"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes(" Scientific name : Incubus")
    |> mes(" Size : Medium")
    |> mes(" Attribute : Shadow")
    |> next()
    |> mes("Explanation :")
    |> mes("This demon attracts humans")
    |> mes("with its stunningly beautiful")
    |> mes("appearance. When it poses as a")
    |> mes("male human, we call it Incubus.")
    |> mes("As a female, we call it Succubus.")
    |> next()
    |> mes("This devil targets people with")
    |> mes("mental vulnerabilities so that")
    |> mes("it can eventually take them to hell.")
    |> close()
  end
end
