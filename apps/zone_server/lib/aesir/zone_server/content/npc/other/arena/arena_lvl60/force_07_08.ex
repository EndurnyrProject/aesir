defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl60.Force0708 do
  @moduledoc """
  Entrance to room 8 of the level-60 solo Arena.

  ## Behavior

  - Announces the room 8 objective, then warps the entrant into the room.
  - Enables the entrance to room 9 after the warp.

  ## Credits

  - SinSloth (original script)
  - L0ne_W0lf (coordinate correction)
  - Samuray22 (effect constants)
  - Euphy (label standardization and script updates)

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl60.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "force_2-1",
        x: 155,
        y: 26,
        dir: 1,
        sprite: 45,
        name: "force_07_08",
        scope: :shared,
        unique_name: "force_07_08#60",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx) do
    ctx
    |> donpcevent("Minilover#arena::On08_Start")
    |> warp("force_2-1", 132, 26)
    |> enablenpc("force_08_09#60")
  end

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)
end
