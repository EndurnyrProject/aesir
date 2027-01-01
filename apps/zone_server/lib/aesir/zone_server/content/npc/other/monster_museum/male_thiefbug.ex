defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.MaleThiefbug do
  @moduledoc """
  Displays Male Thiefbug at the Monster Museum.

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
        x: 16,
        y: 104,
        dir: 5,
        sprite: 1054,
        name: "Male Thiefbug",
        scope: :shared,
        unique_name: "Male Thiefbug#yuno"
      }
    ]

  @impl true
  def on_talk(ctx), do: ctx
end
