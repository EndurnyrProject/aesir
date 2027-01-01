defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl70.ForceExit do
  @moduledoc """
  Exit from the level-70 solo Arena course.

  ## Behavior

  - Stops the course timer and starts the one-minute countdown for the exit portal.
  - Warps everyone on the course map to the post-course area.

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
        x: 99,
        y: 124,
        dir: 1,
        sprite: 45,
        name: "force_exit",
        scope: :shared,
        unique_name: "force_exit#70",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx) do
    ctx
    |> donpcevent("Cadillac#arena::OnTimerOff")
    |> donpcevent("#arn_timer_70::OnEnable")
    |> mapwarp("force_3-1", "prt_are_in", 22, 87, 0, 0)
  end

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)
end
