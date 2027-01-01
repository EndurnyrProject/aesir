defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl80.Force02mob do
  @moduledoc """
  Monsters to defeat in the second room of the level 80 solo course.

  ## Behavior

  - Spawns 3 Marionette, 6 Zombie, a Deviruchi, 4 Skel Prisoner and a Raydric Archer when the
    room starts.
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
    spawn: [%{name: "force_02mob", scope: :shared, unique_name: "force_02mob#80"}]

  @map "force_4-1"
  @on_mob_dead "force_02mob#80::OnMyMobDead"

  @impl true
  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnEnable", ctx) do
    ctx
    |> summon(1459, "Marionette", [{24, 80}, {23, 110}, {26, 90}])
    |> summon(1394, "Zombie", [{28, 75}, {24, 90}, {28, 85}])
    |> summon(1433, "Deviruchi", [{24, 82}])
    |> summon(1479, "Skel Prisoner", [{28, 86}, {27, 73}, {26, 118}, {25, 127}])
    |> summon(1394, "Zombie", [{28, 128}, {27, 100}, {29, 90}])
    |> summon(1453, "Raydric Archer", [{28, 128}])
  end

  def on_event("OnMyMobDead", ctx) do
    if mobcount(ctx, @map, @on_mob_dead) < 1 do
      ctx |> donpcevent("Octus#arena::On02_End") |> donpcevent("arena#80::OnReset_02")
    else
      ctx
    end
  end

  @impl true
  def on_talk(ctx), do: on_event("OnReset", ctx)

  defp summon(ctx, mob_id, name, cells) do
    Enum.reduce(cells, ctx, fn {x, y}, ctx ->
      summon_mob(ctx, mob_id: mob_id, map: @map, at: {x, y}, name: name, event: @on_mob_dead)
    end)
  end
end
