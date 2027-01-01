defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl80.Force06ex do
  @moduledoc """
  Announces the goal of the sixth room of the level 80 solo course.

  ## Behavior

  - The sixth room has no obstacle monsters.
  - Nothing in the course triggers it: the gate into the room makes the same announcement.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - Samuray22
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl80.txt
  - LLM-assisted Elixir refactor
  - Fixed the event name: the original triggers `Octus#arena::On06_start`, but the guide defines
    `On06_Start` and event names are case-sensitive.
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "force_06ex", scope: :shared, unique_name: "force_06ex#80"}]

  @impl true
  def on_event("OnEnable", ctx), do: donpcevent(ctx, "Octus#arena::On06_Start")

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)
end
