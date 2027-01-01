defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl60.Force06ex do
  @moduledoc """
  Obstacle monsters of the sixth room of the level 60 solo course.

  ## Behavior

  - Lines both sides of the room with 24 Greatest General when the room starts.
  - Spawns a Sidewinder, a Hermit Plant or a Cruiser on a random cell for each Miyabi Doll
    killed before the last one.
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
    spawn: [%{name: "force_06ex", scope: :shared, unique_name: "force_06ex#60"}]

  @map "force_2-1"
  @on_mob_dead "force_06ex#60::OnMyMobDead"

  @impl true
  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnEnable", ctx) do
    cells = for y <- 130..75//-5, x <- [169, 178], do: {x, y}

    summon(ctx, 1541, "Greatest General", cells)
  end

  def on_event("OnSubOn", ctx) do
    {mob_id, name} =
      Enum.random([{1424, "Sidewinder"}, {1565, "Hermit Plant"}, {1443, "Cruiser"}])

    at = {Enum.random(170..177), Enum.random(70..120)}

    summon_mob(ctx, mob_id: mob_id, map: @map, at: at, name: name, event: @on_mob_dead)
  end

  def on_event("OnMyMobDead", ctx), do: ctx

  @impl true
  def on_talk(ctx), do: on_event("OnReset", ctx)

  defp summon(ctx, mob_id, name, cells) do
    Enum.reduce(cells, ctx, fn {x, y}, ctx ->
      summon_mob(ctx, mob_id: mob_id, map: @map, at: {x, y}, name: name, event: @on_mob_dead)
    end)
  end
end
