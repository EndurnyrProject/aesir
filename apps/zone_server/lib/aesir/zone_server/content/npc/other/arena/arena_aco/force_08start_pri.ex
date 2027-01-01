defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Force08startPri do
  @moduledoc """
  Stage 8 trigger for the Priest Arena track.

  ## Behavior

  - Announces the boss stage and opens its entrance without healing the player.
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
        x: 132,
        y: 26,
        dir: 0,
        sprite: -1,
        name: "force_08start",
        scope: :shared,
        unique_name: "force_08start#pri",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx) do
    ctx
    |> donpcevent("Trocco#aco2::On08_Start")
    |> donpcevent("arena_aco2::OnReset_08")
    |> disablenpc("force_08start#pri")
  end

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)
end
