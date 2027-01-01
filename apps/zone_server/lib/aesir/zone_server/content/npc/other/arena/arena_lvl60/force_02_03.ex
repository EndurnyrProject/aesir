defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl60.Force0203 do
  @moduledoc """
  Entrance to room 3 of the level-60 solo Arena.

  ## Behavior

  - Resets room 2 and starts the room 3 encounter before transferring the entrant.
  - Announces the room 3 objective, then warps the entrant into the room.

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
        x: 25,
        y: 134,
        dir: 1,
        sprite: 45,
        name: "force_02_03",
        scope: :shared,
        unique_name: "force_02_03#60",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx) do
    ctx
    |> donpcevent("arena#60::OnReset_02")
    |> donpcevent("Minilover#arena::On03_Start")
    |> warp("force_2-1", 25, 159)
  end

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)
end
