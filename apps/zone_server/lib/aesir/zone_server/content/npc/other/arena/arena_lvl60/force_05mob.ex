defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl60.Force05mob do
  @moduledoc """
  Monsters to defeat in the fifth room of the level 60 solo course.

  ## Behavior

  - Spawns a Drainliar, a Myst, 2 Orc Skeleton and a Raggler and calls the obstacle monsters
    when the room starts.
  - When all of them are dead, the guide announces it and the next room opens.
  - A course reset removes the ones still alive.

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
    spawn: [%{name: "force_05mob", scope: :shared, unique_name: "force_05mob#60"}]

  @map "force_2-1"
  @on_mob_dead "force_05mob#60::OnMyMobDead"

  @impl true
  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnEnable", ctx) do
    ctx
    |> donpcevent("force_05ex#60::OnSummonMob_05")
    |> summon(1434, "Drainliar", [{163, 173}])
    |> summon(1553, "Myst", [{173, 173}])
    |> summon(1462, "Orc Skeleton", [{181, 173}, {171, 177}])
    |> summon(1445, "Raggler", [{173, 181}])
  end

  def on_event("OnMyMobDead", ctx) do
    if mobcount(ctx, @map, @on_mob_dead) < 1 do
      ctx |> donpcevent("Minilover#arena::On05_End") |> donpcevent("arena#60::OnReset_05")
    else
      ctx
    end
  end

  @impl true
  def on_talk(ctx), do: on_event("OnReset", ctx)

  defp summon(ctx, mob_id, name, cells) do
    Enum.reduce(cells, ctx, fn {x, y}, ctx ->
      summon_mob(ctx, mob_id: mob_id, map: @map, at: {x, y}, name: name, event: @on_mob_dead)
    end)
  end
end
