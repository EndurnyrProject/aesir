defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Force06startAco do
  @moduledoc """
  Stage 6 trigger for the Acolyte Arena track.

  ## Behavior

  - Spawns Hydras and opens the next exit without requiring any kills.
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
        x: 174,
        y: 130,
        dir: 0,
        sprite: -1,
        name: "force_06start",
        scope: :shared,
        unique_name: "force_06start#aco",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx) do
    ctx
    |> donpcevent("force_06mob#aco::OnEnable")
    |> donpcevent("arena_aco1::OnReset_06")
    |> disablenpc("force_06start#aco")
  end

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)
end
