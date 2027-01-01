defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl70.Force03mob do
  @moduledoc """
  Monsters to defeat in the third room of the level 70 solo course.

  ## Behavior

  - Spawns 2 Parasite and a Blood Butterfly and calls the obstacle monsters when the room
    starts.
  - When all of them are dead, the guide announces it and the next room opens.
  - Every death also brings another set of obstacle monsters.
  - A course reset removes the ones still alive.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - Samuray22
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl70.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "force_03mob", scope: :shared, unique_name: "force_03mob#70"}]

  @map "force_3-1"
  @on_mob_dead "force_03mob#70::OnMyMobDead"

  @impl true
  def on_event("OnEnable", ctx) do
    ctx
    |> donpcevent("force_03ex#70::OnSummonMob_03")
    |> summon(1555, "Parasite", [{23, 174}, {33, 173}])
    |> summon(1526, "Blood Butterfly", [{26, 166}])
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnMyMobDead", ctx) do
    ctx = donpcevent(ctx, "force_03ex#70::OnSummonMob_03")

    if mobcount(ctx, @map, @on_mob_dead) < 1 do
      ctx |> donpcevent("Cadillac#arena::On03_End") |> donpcevent("arena#70::OnReset_03")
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
