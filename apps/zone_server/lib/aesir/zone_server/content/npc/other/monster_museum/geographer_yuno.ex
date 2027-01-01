defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.GeographerYuno do
  @moduledoc """
  Displays Geographer at the Monster Museum.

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
        x: 48,
        y: 108,
        dir: 3,
        sprite: 1368,
        name: "Geographer",
        scope: :shared,
        unique_name: "Geographer#yuno"
      }
    ]

  @impl true
  def on_talk(ctx), do: ctx
end
