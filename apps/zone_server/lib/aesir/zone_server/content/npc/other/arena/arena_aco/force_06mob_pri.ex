defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Force06mobPri do
  @moduledoc """
  Monsters to defeat in the sixth room of the Priest course.

  ## Behavior

  - Spawns 1 Khalitzburg for a player below base level 70, 2 below level 80, or 4 from level
    80 on.
  - When all of them are dead, the obstacle monsters are removed, the guide announces it and
    the next room opens.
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
    spawn: [%{name: "force_06mob", scope: :shared, unique_name: "force_06mob#pri"}]

  @map "force_5-1"
  @on_mob_dead "force_06mob#pri::OnMyMobDead"

  @impl true
  def on_event("OnOn1", ctx) do
    ctx
    |> donpcevent("Trocco#aco2::On06_Start")
    |> summon_mob(
      mob_id: 1438,
      map: @map,
      at: {Enum.random(170..178), Enum.random(67..131)},
      name: "Khalitzburg",
      event: @on_mob_dead
    )
  end

  def on_event("OnOn2", ctx) do
    ctx
    |> donpcevent("Trocco#aco2::On06_Start")
    |> summon_group(2)
  end

  def on_event("OnOn3", ctx) do
    ctx
    |> donpcevent("Trocco#aco2::On06_Start")
    |> summon_group(4)
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnMyMobDead", ctx) do
    if mobcount(ctx, @map, @on_mob_dead) < 1 do
      ctx
      |> donpcevent("force_06ex#pri::OnReset")
      |> donpcevent("Trocco#aco2::On06_End")
      |> donpcevent("arena_aco2::OnReset_06")
    else
      ctx
    end
  end

  @impl true
  def on_talk(ctx), do: on_event("OnOn1", ctx)

  defp summon_group(ctx, amount) do
    summon_mob_area(ctx,
      mob_id: 1438,
      map: @map,
      area: {170, 67, 178, 131},
      amount: amount,
      name: "Khalitzburg",
      event: @on_mob_dead
    )
  end
end
