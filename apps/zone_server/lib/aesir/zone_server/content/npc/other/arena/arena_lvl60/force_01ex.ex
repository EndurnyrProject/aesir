defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl60.Force01ex do
  @moduledoc """
  Obstacle monsters of the first room of the level 60 solo course.

  ## Behavior

  - Each call spawns a Rotar Zairo.
  - Killing them does not count towards the room; they are removed when it is cleared or the
    course resets.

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
    spawn: [%{name: "force_01ex", scope: :shared, unique_name: "force_01ex#60"}]

  @map "force_2-1"
  @on_mob_dead "force_01ex#60::OnMyMobDead"

  @impl true
  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnEnable", ctx) do
    summon_mob(ctx,
      mob_id: 1392,
      map: @map,
      at: {25, 25},
      name: "Rotar Zairo",
      event: @on_mob_dead
    )
  end

  def on_event("OnMyMobDead", ctx), do: ctx

  @impl true
  def on_talk(ctx), do: on_event("OnReset", ctx)
end
