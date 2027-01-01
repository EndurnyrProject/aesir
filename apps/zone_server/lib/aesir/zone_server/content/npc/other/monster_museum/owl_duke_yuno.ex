defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.OwlDukeYuno do
  @moduledoc """
  Displays Owl Duke at the Monster Museum.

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
        x: 46,
        y: 96,
        dir: 3,
        sprite: 1320,
        name: "Owl Duke",
        scope: :shared,
        unique_name: "Owl Duke#yuno"
      }
    ]

  @impl true
  def on_talk(ctx), do: ctx
end
