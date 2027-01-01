defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Force05ex do
  @moduledoc """
  Obstacle monsters of the fifth room of the Priest course.

  ## Behavior

  - Spawns 10 Hydra for a player below base level 70, or 10 Penomena from level 70 on.
  - Killing them is optional: clearing the room removes the ones still alive, and so does a
    course reset.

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
    spawn: [%{name: "force_05ex", scope: :shared, unique_name: "force_05ex#pri"}]

  @map "force_5-1"
  @on_mob_dead "force_05ex#pri::OnMyMobDead"

  @impl true
  def on_event("OnOn1", ctx) do
    summon_mob_area(ctx,
      mob_id: 1579,
      map: @map,
      area: {161, 159, 187, 190},
      amount: 10,
      name: "Hydra",
      event: @on_mob_dead
    )
  end

  def on_event("OnOn2", ctx) do
    summon_mob_area(ctx,
      mob_id: 1441,
      map: @map,
      area: {161, 159, 187, 190},
      amount: 10,
      name: "Penomena",
      event: @on_mob_dead
    )
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnMyMobDead", ctx), do: ctx

  @impl true
  def on_talk(ctx), do: on_event("OnOn1", ctx)
end
