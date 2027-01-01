defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.Arclouse do
  @moduledoc """
  Describes the Arclouz exhibit at the Monster Museum.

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
        y: 111,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#ARCLOUSE"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes(" Scientific name : Arclouz")
    |> mes(" Size : Medium")
    |> mes(" Attribute : Earth")
    |> next()
    |> mes("Explanation :")
    |> mes("Hard shelled monster that coils")
    |> mes("its body to attack its enemy.")
    |> mes("Arclouz tend to stay in groups")
    |> mes("and are very aggressive")
    |> mes("creatures.")
    |> next()
    |> mes("They have incredibly fast")
    |> mes("movement speed, contrary to")
    |> mes("their looks, and are often")
    |> mes("compared to PecoPecos.")
    |> close()
  end
end
