defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl70.Force07mob do
  @moduledoc """
  Monsters to defeat in the seventh room of the level 70 solo course.

  ## Behavior

  - Spawns an Alice and calls the obstacle monsters when the room starts.
  - When it dies, the guide announces it and the next room opens.
  - A course reset removes it.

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
    spawn: [%{name: "force_07mob", scope: :shared, unique_name: "force_07mob#70"}]

  @map "force_3-1"
  @on_mob_dead "force_07mob#70::OnMyMobDead"

  @impl true
  def on_event("OnEnable", ctx) do
    ctx
    |> donpcevent("force_07ex#70::OnSummonMob_07")
    |> summon_mob(mob_id: 1521, map: @map, at: {174, 25}, name: "Alice", event: @on_mob_dead)
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnMyMobDead", ctx) do
    if mobcount(ctx, @map, @on_mob_dead) < 1 do
      ctx |> donpcevent("Cadillac#arena::On07_End") |> donpcevent("arena#70::OnReset_07")
    else
      ctx
    end
  end

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)
end
