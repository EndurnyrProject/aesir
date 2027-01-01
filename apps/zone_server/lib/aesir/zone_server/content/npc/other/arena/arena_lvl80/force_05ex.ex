defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl80.Force05ex do
  @moduledoc """
  Obstacle monsters of the fifth room of the level 80 solo course.

  ## Behavior

  - Each call spawns 4 Petite.
  - Killing them does not count towards the room; they are removed when it is cleared or the
    course resets.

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
    spawn: [%{name: "force_05ex", scope: :shared, unique_name: "force_05ex#80"}]

  @map "force_4-1"
  @on_mob_dead "force_05ex#80::OnMyMobDead"

  @impl true
  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnSummonMob_05", ctx) do
    summon(ctx, 1466, "Petite", [{168, 190}, {173, 166}, {171, 176}, {188, 167}])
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
