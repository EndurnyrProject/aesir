defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Force02startAco do
  @moduledoc """
  Stage 2 trigger for the Acolyte Arena track.

  ## Behavior

  - Resets the Drops gate flag before starting the encounter.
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
        x: 25,
        y: 69,
        dir: 0,
        sprite: -1,
        name: "force_02start",
        scope: :shared,
        unique_name: "force_02start#aco",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx) do
    ctx
    |> set_server_temp_var("drop_gate", 0)
    |> donpcevent("force_02mob#aco::OnEnable")
    |> disablenpc("force_02start#aco")
  end

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)
end
