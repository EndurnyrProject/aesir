defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Force04startAco do
  @moduledoc """
  Stage 4 trigger for the Acolyte Arena track.

  ## Behavior

  - Announces the rest stop, opens the next exit, then restores 50% of maximum HP and SP.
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
        x: 69,
        y: 174,
        dir: 0,
        sprite: -1,
        name: "force_04start",
        scope: :shared,
        unique_name: "force_04start#aco",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx) do
    ctx
    |> donpcevent("Trocco#aco1::On04_Start")
    |> donpcevent("arena_aco1::OnReset_04")
    |> percent_heal(hp: 50, sp: 50)
    |> disablenpc("force_04start#aco")
  end

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)
end
