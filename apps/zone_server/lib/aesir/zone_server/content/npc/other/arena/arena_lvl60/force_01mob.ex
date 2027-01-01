defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl60.Force01mob do
  @moduledoc """
  Monsters to defeat in the first room of the level 60 solo course.

  ## Behavior

  - Spawns 2 Goblin Archer and 8 Goblin and calls the obstacle monsters when the room starts.
  - When fewer than 6 of them are left, the guide announces it, the rest are removed and the
    next room opens.
  - A course reset removes the ones still alive.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - L0ne_W0lf
    - Samuray22
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl60.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "force_01mob", scope: :shared, unique_name: "force_01mob#60"}]

  @map "force_2-1"
  @on_mob_dead "force_01mob#60::OnMyMobDead"

  @impl true
  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnEnable", ctx) do
    ctx
    |> donpcevent("force_01ex#60::OnEnable")
    |> summon(1577, "Goblin Archer", [{25, 32}])
    |> summon(1534, "Goblin", [{21, 26}])
    |> summon(1536, "Goblin", [{25, 36}])
    |> summon(1534, "Goblin", [{25, 15}])
    |> summon(1536, "Goblin", [{40, 30}])
    |> summon(1534, "Goblin", [{25, 24}])
    |> summon(1536, "Goblin", [{25, 9}])
    |> summon(1577, "Goblin Archer", [{28, 15}])
    |> summon(1536, "Goblin", [{12, 33}])
    |> summon(1535, "Goblin", [{24, 20}])
  end

  def on_event("OnMyMobDead", ctx) do
    if mobcount(ctx, @map, @on_mob_dead) < 6 do
      ctx |> donpcevent("Minilover#arena::On01_End") |> donpcevent("arena#60::OnReset_01")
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
