defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.ChepetYuno do
  @moduledoc """
  Displays Chepet at the Monster Museum.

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
        x: 15,
        y: 27,
        dir: 5,
        sprite: 1250,
        name: "Chepet",
        scope: :shared,
        unique_name: "Chepet#yuno"
      }
    ]

  @impl true
  def on_talk(ctx), do: ctx
end
