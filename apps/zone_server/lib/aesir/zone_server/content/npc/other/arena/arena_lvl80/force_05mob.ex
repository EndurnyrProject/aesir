defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl80.Force05mob do
  @moduledoc """
  Monsters to defeat in the fifth room of the level 80 solo course.

  ## Behavior

  - Spawns 4 Petite when the room starts.
  - When all of them are dead, the guide announces it and the next room opens.
  - Every death before the last one brings more obstacle monsters.
  - A course reset removes the ones still alive.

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
    spawn: [%{name: "force_05mob", scope: :shared, unique_name: "force_05mob#80"}]

  @map "force_4-1"
  @on_mob_dead "force_05mob#80::OnMyMobDead"

  @impl true
  def on_event("OnEnable", ctx) do
    summon(ctx, 1465, "Petite", [{164, 174}, {169, 159}, {174, 183}, {177, 170}])
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnMyMobDead", ctx) do
    if mobcount(ctx, @map, @on_mob_dead) < 1 do
      ctx |> donpcevent("Octus#arena::On05_End") |> donpcevent("arena#80::OnReset_05")
    else
      donpcevent(ctx, "force_05ex#80::OnSummonMob_05")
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
