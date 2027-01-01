defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.Penomena do
  @moduledoc """
  Displays Penomena at the Monster Museum.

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
        x: 39,
        y: 39,
        dir: 3,
        sprite: 1216,
        name: "Penomena",
        scope: :shared,
        unique_name: "Penomena#yuno"
      }
    ]

  @impl true
  def on_talk(ctx), do: ctx
end
