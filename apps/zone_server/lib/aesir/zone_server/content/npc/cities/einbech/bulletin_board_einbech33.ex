defmodule Aesir.ZoneServer.Content.Npc.Cities.Einbech.BulletinBoardEinbech33 do
  @moduledoc """
  Marks Einbech’s freight train station.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Muad_Dib

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor reviewed by Cλstor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "einbech",
        x: 158,
        y: 189,
        dir: 4,
        sprite: 858,
        name: "Bulletin Board",
        scope: :shared,
        unique_name: "Bulletin Board#einbech33"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx |> mes(" ") |> mes(" Freight Train Station ") |> mes(" ") |> close()
  end
end
