defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Force09startAco do
  @moduledoc """
  Stage 9 trigger for the Acolyte Arena track.

  ## Behavior

  - Announces and starts the final encounter with Zombie Prisoners, Skel Prisoners, and Zombies.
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
        x: 99,
        y: 82,
        dir: 0,
        sprite: -1,
        name: "force_09start",
        scope: :shared,
        unique_name: "force_09start#aco",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx) do
    ctx
    |> donpcevent("Trocco#aco1::On09_Start")
    |> donpcevent("force_09mob#aco::OnEnable")
    |> disablenpc("force_09start#aco")
  end

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)
end
