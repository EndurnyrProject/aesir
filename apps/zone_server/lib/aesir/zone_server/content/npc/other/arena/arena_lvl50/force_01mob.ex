defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl50.Force01mob do
  @moduledoc """
  Monsters to defeat in the first room of the level 50 solo course.

  ## Behavior

  - Spawns 5 Smokie and calls the obstacle monsters when the room starts.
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
    spawn: [%{name: "force_01mob", scope: :shared, unique_name: "force_01mob#50"}]

  @map "force_1-1"
  @on_mob_dead "force_01mob#50::OnMyMobDead"

  @impl true
  def on_event("OnEnable", ctx) do
    ctx
    |> donpcevent("force_01ex#50::OnSummonMob1")
    |> summon(1561, "Smokie", [{25, 25}, {18, 25}, {32, 25}, {25, 32}, {25, 18}])
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnMyMobDead", ctx) do
    if mobcount(ctx, @map, @on_mob_dead) < 1 do
      ctx |> donpcevent("Heel and Toe#arena::On01_End") |> donpcevent("arena#50::OnReset_01")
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
