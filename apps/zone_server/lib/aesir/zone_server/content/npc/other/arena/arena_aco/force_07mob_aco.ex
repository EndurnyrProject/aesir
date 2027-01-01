defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Force07mobAco do
  @moduledoc """
  Monsters to defeat in the seventh room of the Acolyte course.

  ## Behavior

  - Spawns 3 Archer Skeleton and 2 Firelock Soldier when the room starts.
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
    spawn: [%{name: "force_07mob", scope: :shared, unique_name: "force_07mob#aco"}]

  @map "force_5-1"
  @on_mob_dead "force_07mob#aco::OnMyMobDead"

  @impl true
  def on_event("OnEnable", ctx) do
    ctx
    |> donpcevent("Trocco#aco1::On07_Start")
    |> summon(1420, "Archer Skeleton", [{170, 32}, {184, 23}, {165, 9}])
    |> summon(1523, "Firelock Soldier", [{184, 15}, {189, 23}])
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnMyMobDead", ctx) do
    if mobcount(ctx, @map, @on_mob_dead) < 1 do
      ctx |> donpcevent("Trocco#aco1::On07_End") |> donpcevent("arena_aco1::OnReset_07")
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
