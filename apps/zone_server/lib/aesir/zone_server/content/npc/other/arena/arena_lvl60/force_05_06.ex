defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl60.Force0506 do
  @moduledoc """
  Entrance to room 6 of the level-60 solo Arena.

  ## Behavior

  - Announces the room 6 objective, then warps the entrant into the room.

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
        x: 174,
        y: 155,
        dir: 1,
        sprite: 45,
        name: "force_05_06",
        scope: :shared,
        unique_name: "force_05_06#60",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx) do
    ctx |> donpcevent("Minilover#arena::On06_Start") |> warp("force_2-1", 174, 130)
  end

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)
end
