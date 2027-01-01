defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Force02mobPri do
  @moduledoc """
  Monsters to defeat in the second room of the Priest course.

  ## Behavior

  - Spawns 5 Orc Skeleton for a player below base level 70, or 5 Ghoul from level 70 on.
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
    spawn: [%{name: "force_02mob", scope: :shared, unique_name: "force_02mob#pri"}]

  @map "force_5-1"
  @on_mob_dead "force_02mob#pri::OnMyMobDead"

  @impl true
  def on_event("OnOn1", ctx) do
    ctx
    |> donpcevent("Trocco#aco2::On02_Start")
    |> summon_mob_area(
      mob_id: 1462,
      map: @map,
      area: {22, 69, 29, 130},
      amount: 5,
      name: "Orc Skeleton",
      event: @on_mob_dead
    )
  end

  def on_event("OnOn2", ctx) do
    ctx
    |> donpcevent("Trocco#aco2::On02_Start")
    |> summon_mob_area(
      mob_id: 1423,
      map: @map,
      area: {22, 69, 29, 130},
      amount: 5,
      name: "Ghoul",
      event: @on_mob_dead
    )
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnMyMobDead", ctx) do
    if mobcount(ctx, @map, @on_mob_dead) < 1 do
      ctx |> donpcevent("Trocco#aco2::On02_End") |> donpcevent("arena_aco2::OnReset_02")
    else
      ctx
    end
  end

  @impl true
  def on_talk(ctx), do: on_event("OnOn1", ctx)
end
