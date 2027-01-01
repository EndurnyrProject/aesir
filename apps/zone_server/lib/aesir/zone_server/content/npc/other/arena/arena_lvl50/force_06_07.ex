defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl50.Force0607 do
  @moduledoc """
  Entrance to room 7 of the level-50 solo Arena.

  ## Behavior

  - Announces the room 7 objective, then warps the entrant into the room.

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
        x: 174,
        y: 65,
        dir: 1,
        sprite: 45,
        name: "force_06_07",
        scope: :shared,
        unique_name: "force_06_07#50",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx) do
    ctx |> donpcevent("Heel and Toe#arena::On07_Start") |> warp("force_1-1", 174, 40)
  end

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)
end
