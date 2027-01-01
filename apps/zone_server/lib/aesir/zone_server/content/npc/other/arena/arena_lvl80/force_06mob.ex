defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl80.Force06mob do
  @moduledoc """
  Monsters to defeat in the sixth room of the level 80 solo course.

  ## Behavior

  - Spawns 3 Baphomet Jr., 2 Deviruchi and 3 Alice when the room starts.
  - When all of them are dead, the guide announces it and the next room opens.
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
    spawn: [%{name: "force_06mob", scope: :shared, unique_name: "force_06mob#80"}]

  @map "force_4-1"
  @on_mob_dead "force_06mob#80::OnMyMobDead"

  @impl true
  def on_event("OnEnable", ctx) do
    ctx
    |> summon(1431, "Baphomet Jr.", [{173, 118}, {173, 90}, {177, 72}])
    |> summon(1433, "Deviruchi", [{171, 108}, {171, 85}])
    |> summon(1521, "Alice", [{171, 79}, {175, 118}, {175, 99}])
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnMyMobDead", ctx) do
    if mobcount(ctx, @map, @on_mob_dead) < 1 do
      ctx |> donpcevent("Octus#arena::On06_End") |> donpcevent("arena#80::OnReset_06")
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
