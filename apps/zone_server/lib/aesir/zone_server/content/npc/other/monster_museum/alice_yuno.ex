defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.AliceYuno do
  @moduledoc """
  Displays Alice at the Monster Museum.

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
        x: 10,
        y: 39,
        dir: 5,
        sprite: 1275,
        name: "Alice",
        scope: :shared,
        unique_name: "Alice#yuno"
      }
    ]

  @impl true
  def on_talk(ctx), do: ctx
end
