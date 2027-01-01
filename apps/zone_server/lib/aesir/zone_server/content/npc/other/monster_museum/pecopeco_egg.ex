defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.PecopecoEgg do
  @moduledoc """
  Displays PecoPeco Egg at the Monster Museum.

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
        x: 38,
        y: 50,
        dir: 3,
        sprite: 1047,
        name: "PecoPeco Egg",
        scope: :shared,
        unique_name: "PecoPeco Egg#yuno"
      }
    ]

  @impl true
  def on_talk(ctx), do: ctx
end
