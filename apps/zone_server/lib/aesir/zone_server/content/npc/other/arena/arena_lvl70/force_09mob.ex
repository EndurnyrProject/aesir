defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl70.Force09mob do
  @moduledoc """
  Boss of the level 70 solo course.

  ## Behavior

  - Spawns a Kobold Leader and 3 Kobold and calls the obstacle monsters when the room starts.
  - When all of them are dead, the guide announces the victory, the exit opens, every monster
    left in the course is removed and the finish time is recorded.
  - A course reset removes the ones still alive.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - Samuray22
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl70.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "force_09mob", scope: :shared, unique_name: "force_09mob#70"}]

  @map "force_3-1"
  @on_mob_dead "force_09mob#70::OnMyMobDead"

  @impl true
  def on_event("OnEnable", ctx) do
    ctx
    |> summon(1548, "Kobold Leader", [{99, 99}])
    |> summon(1545, "Kobold", [{98, 99}])
    |> summon(1546, "Kobold", [{100, 99}])
    |> summon(1547, "Kobold", [{99, 98}])
    |> donpcevent("force_09ex#70::OnSummonMob_09")
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnMyMobDead", ctx) do
    if mobcount(ctx, @map, @on_mob_dead) < 1 do
      ctx
      |> donpcevent("Cadillac#arena::On09_End")
      |> donpcevent("arena#70::OnReset_09")
      |> donpcevent("arena#70::OnReset_All")
      |> set_server_var("arena_min70end", gettime(ctx, 2))
      |> set_server_var("arena_sec70end", gettime(ctx, 1))
    else
      ctx
    end
  end

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)

  defp summon(ctx, mob_id, name, cells) do
    Enum.reduce(cells, ctx, fn {x, y}, ctx ->
      summon_mob(ctx, mob_id: mob_id, map: @map, at: {x, y}, name: name, event: @on_mob_dead)
    end)
  end
end
