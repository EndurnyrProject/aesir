defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.AcolyteWaitingRoom do
  @moduledoc """
  Queues players for the Acolyte Class course.

  ## Behavior

  - Admits one challenger at a time, at base level 10 or above, for 1,000 zeny.
  - Moves the challenger to the course, arms its entrance trigger and pauses the queue until
    the course reopens it.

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
        x: 136,
        y: 138,
        dir: 3,
        sprite: 124,
        name: "Acolyte Waiting Room",
        scope: :shared
      }
    ]

  @impl true
  def on_talk(ctx), do: ctx

  @impl true
  def on_event("OnInit", ctx) do
    ctx
    |> waitingroom(
      "Personal Force, Acolyte Class",
      50,
      "Acolyte Waiting Room::OnStartArena",
      1,
      1000,
      10
    )
    |> enablewaitingroomevent()
  end

  def on_event("OnStartArena", ctx) do
    ctx
    |> warpwaitingpc("force_5-1", 99, 12)
    |> enablenpc("arena#aco")
    |> disablewaitingroomevent()
  end

  def on_event("OnStart", ctx), do: enablewaitingroomevent(ctx)
end
