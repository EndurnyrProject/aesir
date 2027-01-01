defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl70.Force0304 do
  @moduledoc """
  Entrance to room 4 of the level-70 solo Arena.

  ## Behavior

  - Announces the room 4 objective, then warps the entrant into the room.

  ## Credits

  - SinSloth (original script)
  - Samuray22 (effect constants)
  - Euphy (label standardization and script updates)

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl70.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "force_3-1",
        x: 44,
        y: 174,
        dir: 1,
        sprite: 45,
        name: "force_03_04",
        scope: :shared,
        unique_name: "force_03_04#70",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx) do
    ctx |> donpcevent("Cadillac#arena::On04_Start") |> warp("force_3-1", 69, 174)
  end

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)
end
