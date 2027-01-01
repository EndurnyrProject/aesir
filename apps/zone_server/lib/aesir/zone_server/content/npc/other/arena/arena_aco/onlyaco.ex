defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Onlyaco do
  @moduledoc """
  Portal to the Acolyte Class side of the arena lobby.

  ## Behavior

  - Moves the Acolyte job family, including Priests and Monks, to the waiting room area.
  - Turns every other class away.

  ## Credits

  - Original from rAthena, authors and Contributors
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
        map: "arena_room",
        x: 114,
        y: 102,
        dir: 0,
        sprite: 45,
        name: "onlyaco",
        scope: :shared,
        unique_name: "onlyaco#arena",
        trigger: {1, 1}
      }
    ]

  alias Aesir.ZoneServer.Script.Rathena

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)

  @impl true
  def on_event("OnTouch_", ctx) do
    if Rathena.job_id(base_class(ctx)) == Rathena.job_id(:acolyte) do
      warp(ctx, "arena_room", 135, 129)
    else
      ctx |> mes("Only Acolyte class are applicable to join this mode.") |> close()
    end
  end
end
