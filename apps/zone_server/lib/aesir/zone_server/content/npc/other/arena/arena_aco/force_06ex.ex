defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Force06ex do
  @moduledoc """
  Obstacle monsters of the sixth room of the Priest course.

  ## Behavior

  - Spawns 5 Permeter when the room starts.
  - Killing them is optional: clearing the room removes the ones still alive.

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
    spawn: [%{name: "force_06ex", scope: :shared, unique_name: "force_06ex#pri"}]

  @map "force_5-1"
  @on_mob_dead "force_06ex#pri::OnMyMobDead"

  @impl true
  def on_event("OnEnable", ctx) do
    summon_mob_area(ctx,
      mob_id: 1314,
      map: @map,
      area: {170, 67, 178, 131},
      amount: 5,
      name: "Permeter",
      event: @on_mob_dead
    )
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnMyMobDead", ctx), do: ctx

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)
end
