defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl60.Lv60WaitingRoom do
  @moduledoc """
  Queues players for the level 60 solo course.

  ## Behavior

  - Admits one challenger at a time for 1,000 zeny.
  - Pauses the queue until the course or the Arena Manager reopens it.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - L0ne_W0lf
    - Samuray22
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl60.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "arena_room",
        x: 38,
        y: 88,
        dir: 5,
        sprite: 124,
        name: "Lv60 Waiting Room",
        scope: :shared
      }
    ]

  @impl true
  def on_talk(ctx), do: ctx

  @impl true
  def on_event("OnInit", ctx) do
    ctx
    |> waitingroom(
      "Individual; Level 60 to 79",
      50,
      "Lv60 Waiting Room::OnStartArena",
      1,
      1000,
      60,
      79
    )
    |> enablewaitingroomevent()
  end

  def on_event("OnStartArena", ctx) do
    ctx
    |> warpwaitingpc("force_2-1", 99, 12)
    |> donpcevent("arena#60::OnStart")
    |> disablewaitingroomevent()
  end

  def on_event("OnStart", ctx), do: enablewaitingroomevent(ctx)
end
