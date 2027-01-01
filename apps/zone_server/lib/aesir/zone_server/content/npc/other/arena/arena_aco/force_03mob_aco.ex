defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Force03mobAco do
  @moduledoc """
  Monsters to defeat in the third room of the Acolyte course.

  ## Behavior

  - Spawns 10 Zombie when the room starts.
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
    spawn: [%{name: "force_03mob", scope: :shared, unique_name: "force_03mob#aco"}]

  @map "force_5-1"
  @on_mob_dead "force_03mob#aco::OnMyMobDead"

  @impl true
  def on_event("OnEnable", ctx) do
    ctx
    |> donpcevent("Trocco#aco1::On03_Start")
    |> summon_mob_area(
      mob_id: 1394,
      map: @map,
      area: {9, 157, 41, 190},
      amount: 10,
      name: "Zombie",
      event: @on_mob_dead
    )
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnMyMobDead", ctx) do
    if mobcount(ctx, @map, @on_mob_dead) < 1 do
      ctx |> donpcevent("Trocco#aco1::On03_End") |> donpcevent("arena_aco1::OnReset_03")
    else
      ctx
    end
  end

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)
end
