defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.OwlDukeYunoIn03 do
  @moduledoc """
  Describes the Owl Duke exhibit at the Monster Museum.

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
        x: 44,
        y: 96,
        dir: 1,
        sprite: 111,
        name: "",
        scope: :shared,
        unique_name: "#OWL_DUKE"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes(" ")
    |> mes(" Scientific name : Owl Duke")
    |> mes(" Size : Large")
    |> mes(" Attribute : Neutral ")
    |> next()
    |> mes("Explanation:")
    |> mes("An owl that wears a count costume.")
    |> mes("It's very intimidating looking")
    |> mes("with its dark, yet suave look.")
    |> mes("Owl Duke is not actually an owl,")
    |> mes("but a devil with very sharp claws")
    |> mes("on its big feet.")
    |> next()
    |> mes("It's skillful at using many")
    |> mes("lightning magic spells. When")
    |> mes("you see it attacking an enemy,")
    |> mes("you can sense the Owl Duke's")
    |> mes("aristocratic pompousness.")
    |> close()
  end
end
