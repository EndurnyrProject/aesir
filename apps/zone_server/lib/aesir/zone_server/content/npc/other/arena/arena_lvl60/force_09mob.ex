defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl60.Force09mob do
  @moduledoc """
  Boss of the level 60 solo course.

  ## Behavior

  - Spawns a Goblin Leader and calls the obstacle monsters when the room starts.
  - When it dies, the guide announces the victory, the exit opens, every monster left in the
    course is removed and the finish time is recorded.
  - A course reset removes it.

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
    spawn: [%{name: "force_09mob", scope: :shared, unique_name: "force_09mob#60"}]

  @map "force_2-1"
  @on_mob_dead "force_09mob#60::OnMyMobDead"

  @impl true
  def on_event("OnEnable", ctx) do
    ctx
    |> donpcevent("force_09ex#60::OnSummonMob_09")
    |> summon_mob(
      mob_id: 1539,
      map: @map,
      at: {99, 99},
      name: "Goblin Leader",
      event: @on_mob_dead
    )
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnMyMobDead", ctx) do
    if mobcount(ctx, @map, @on_mob_dead) < 1 do
      ctx
      |> donpcevent("Minilover#arena::On09_End")
      |> donpcevent("arena#60::OnReset_09")
      |> donpcevent("arena#60::OnReset_All")
      |> set_server_var("arena_min60end", gettime(ctx, 2))
      |> set_server_var("arena_sec60end", gettime(ctx, 1))
    else
      ctx
    end
  end

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)
end
