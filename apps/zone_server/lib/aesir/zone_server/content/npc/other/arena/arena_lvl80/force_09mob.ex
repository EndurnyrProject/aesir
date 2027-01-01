defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl80.Force09mob do
  @moduledoc """
  Boss of the level 80 solo course.

  ## Behavior

  - Spawns an Ancient Mummy and calls the obstacle monsters when the room starts.
  - When it dies, the guide announces the victory, the exit opens, every monster left in the
    course is removed and the finish time is recorded.
  - A course reset removes it.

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
    spawn: [%{name: "force_09mob", scope: :shared, unique_name: "force_09mob#80"}]

  @map "force_4-1"
  @on_mob_dead "force_09mob#80::OnMyMobDead"

  @impl true
  def on_event("OnEnable", ctx) do
    ctx
    |> summon_mob(
      mob_id: 1522,
      map: @map,
      at: {99, 99},
      name: "Ancient Mummy",
      event: @on_mob_dead
    )
    |> donpcevent("force_09ex#80::OnSummonMob_09")
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnMyMobDead", ctx) do
    if mobcount(ctx, @map, @on_mob_dead) < 1 do
      ctx
      |> donpcevent("Octus#arena::On09_End")
      |> donpcevent("arena#80::OnReset_09")
      |> donpcevent("arena#80::OnReset_All")
      |> set_server_var("arena_min80end", gettime(ctx, 2))
      |> set_server_var("arena_sec80end", gettime(ctx, 1))
    else
      ctx
    end
  end

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)
end
