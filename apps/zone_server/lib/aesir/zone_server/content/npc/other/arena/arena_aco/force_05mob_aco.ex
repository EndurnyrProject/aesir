defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Force05mobAco do
  @moduledoc """
  Monsters to defeat in the fifth room of the Acolyte course.

  ## Behavior

  - Spawns 8 Orc Zombie when the room starts.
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
    spawn: [%{name: "force_05mob", scope: :shared, unique_name: "force_05mob#aco"}]

  @map "force_5-1"
  @on_mob_dead "force_05mob#aco::OnMyMobDead"

  @impl true
  def on_event("OnEnable", ctx) do
    ctx
    |> donpcevent("Trocco#aco1::On05_Start")
    |> summon_mob_area(
      mob_id: 1463,
      map: @map,
      area: {159, 157, 187, 190},
      amount: 8,
      name: "Orc Zombie",
      event: @on_mob_dead
    )
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnMyMobDead", ctx) do
    if mobcount(ctx, @map, @on_mob_dead) < 1 do
      ctx |> donpcevent("Trocco#aco1::On05_End") |> donpcevent("arena_aco1::OnReset_05")
    else
      ctx
    end
  end

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)
end
