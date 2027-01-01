defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl80.Lv80WaitingRoom do
  @moduledoc """
  Queues players for the level 80 solo course.

  ## Behavior

  - Admits one challenger at a time for 1,000 zeny.
  - Pauses the queue until the course or the Arena Manager reopens it.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - Samuray22
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl80.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "arena_room",
        x: 147,
        y: 42,
        dir: 1,
        sprite: 124,
        name: "Lv80 Waiting Room",
        scope: :shared
      }
    ]

  @impl true
  def on_talk(ctx), do: ctx

  @impl true
  def on_event("OnInit", ctx) do
    ctx
    |> waitingroom(
      "Individual; Level 80 to 275",
      50,
      "Lv80 Waiting Room::OnStartArena",
      1,
      1000,
      80
    )
    |> enablewaitingroomevent()
  end

  def on_event("OnStartArena", ctx) do
    ctx
    |> warpwaitingpc("force_4-1", 99, 12)
    |> donpcevent("arena#80::OnStart")
    |> disablewaitingroomevent()
  end

  def on_event("OnStart", ctx), do: enablewaitingroomevent(ctx)
end
