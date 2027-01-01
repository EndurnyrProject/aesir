defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.MarineSphereYuno do
  @moduledoc """
  Displays Marine Sphere at the Monster Museum.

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
        y: 100,
        dir: 3,
        sprite: 1142,
        name: "Marine Sphere",
        scope: :shared,
        unique_name: "Marine Sphere#yuno"
      }
    ]

  @impl true
  def on_talk(ctx), do: ctx
end
