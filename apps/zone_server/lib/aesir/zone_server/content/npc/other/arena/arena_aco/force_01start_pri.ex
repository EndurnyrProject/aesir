defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Force01startPri do
  @moduledoc """
  Stage 1 trigger for the Priest Arena track.

  ## Behavior

  - Starts the Zombie encounter.
  - Disables the trigger after activation.

  ## Credits

  - Original from rAthena, authors and contributors:
    - L0ne_W0lf
    - Kisuka
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_aco.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "force_5-1",
        x: 40,
        y: 26,
        dir: 0,
        sprite: -1,
        name: "force_01start",
        scope: :shared,
        unique_name: "force_01start#pri",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx) do
    ctx
    |> donpcevent("force_01mob#pri::OnEnable")
    |> disablenpc("force_01start#pri")
  end

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)
end
