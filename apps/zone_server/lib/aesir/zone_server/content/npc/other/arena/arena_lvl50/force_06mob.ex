defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl50.Force06mob do
  @moduledoc """
  Monsters to defeat in the sixth room of the level 50 solo course.

  ## Behavior

  - Spawns 5 Drops and calls the obstacle monsters when the room starts.
  - When all of them are dead, the guide announces it and the next room opens.
  - A course reset removes the ones still alive.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - Samuray22
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl50.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "force_06mob", scope: :shared, unique_name: "force_06mob#50"}]

  @map "force_1-1"
  @on_mob_dead "force_06mob#50::OnMyMobDead"

  @impl true
  def on_event("OnEnable", ctx) do
    ctx
    |> donpcevent("force_06ex#50::OnSummonMob_06")
    |> summon(1572, "Drops", [{173, 90}, {173, 79}, {172, 70}, {175, 70}, {171, 118}])
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnMyMobDead", ctx) do
    if mobcount(ctx, @map, @on_mob_dead) < 1 do
      ctx |> donpcevent("Heel and Toe#arena::On06_End") |> donpcevent("arena#50::OnReset_06")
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
