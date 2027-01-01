defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.MandragoraYuno do
  @moduledoc """
  Displays Mandragora at the Monster Museum.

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
        y: 104,
        dir: 3,
        sprite: 1020,
        name: "Mandragora",
        scope: :shared,
        unique_name: "Mandragora#yuno"
      }
    ]

  @impl true
  def on_talk(ctx), do: ctx
end
