defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl50.Force0708 do
  @moduledoc """
  Entrance to room 8 of the level-50 solo Arena.

  ## Behavior

  - Announces the room 8 objective, then warps the entrant into the room.
  - Enables the entrance to room 9 after the warp.

  ## Credits

  - SinSloth (original script)
  - Samuray22 (effect constants)
  - Euphy (label standardization and script updates)

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl50.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "force_1-1",
        x: 155,
        y: 26,
        dir: 1,
        sprite: 45,
        name: "force_07_08",
        scope: :shared,
        unique_name: "force_07_08#50",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx) do
    ctx
    |> donpcevent("Heel and Toe#arena::On08_Start")
    |> warp("force_1-1", 132, 26)
    |> enablenpc("force_08_09#50")
  end

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)
end
