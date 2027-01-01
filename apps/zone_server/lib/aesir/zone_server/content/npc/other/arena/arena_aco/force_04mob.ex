defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Force04mob do
  @moduledoc """
  Monsters to defeat in the fourth room of the Priest course.

  ## Behavior

  - Below base level 90, spawns an Evil Druid, a Wraith, a Zombie Prisoner and a Skeleton
    Prisoner at random cells.
  - From level 90 on, spawns 2 of each except the Skeleton Prisoner, which stays alone.
  - The Wraith is shown as "Wrath" and the Skeleton Prisoner as "Skel Prisoner".
  - When all of them are dead, the guide announces it and the next room opens.
  - A course reset removes the ones still alive.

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
    spawn: [%{name: "force_04mob", scope: :shared, unique_name: "force_04mob#pri"}]

  @map "force_5-1"
  @on_mob_dead "force_04mob#pri::OnMyMobDead"

  @impl true
  def on_event("OnOn1", ctx) do
    ctx
    |> donpcevent("Trocco#aco2::On04_Start")
    |> summon_one(1435, "Evil Druid")
    |> summon_one(1475, "Wrath")
    |> summon_one(1480, "Zombie Prisoner")
    |> summon_one(1479, "Skel Prisoner")
  end

  def on_event("OnOn2", ctx) do
    ctx
    |> donpcevent("Trocco#aco2::On04_Start")
    |> summon_pair(1435, "Evil Druid")
    |> summon_pair(1475, "Wrath")
    |> summon_pair(1480, "Zombie Prisoner")
    |> summon_one(1479, "Skel Prisoner")
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnMyMobDead", ctx) do
    if mobcount(ctx, @map, @on_mob_dead) < 1 do
      ctx |> donpcevent("Trocco#aco2::On04_End") |> donpcevent("arena_aco2::OnReset_04")
    else
      ctx
    end
  end

  @impl true
  def on_talk(ctx), do: on_event("OnOn1", ctx)

  defp summon_one(ctx, mob_id, name) do
    summon_mob(ctx,
      mob_id: mob_id,
      map: @map,
      at: {Enum.random(71..130), Enum.random(170..178)},
      name: name,
      event: @on_mob_dead
    )
  end

  defp summon_pair(ctx, mob_id, name) do
    summon_mob_area(ctx,
      mob_id: mob_id,
      map: @map,
      area: {71, 170, 130, 178},
      amount: 2,
      name: name,
      event: @on_mob_dead
    )
  end
end
