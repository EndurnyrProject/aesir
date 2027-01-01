defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Force07mobPri do
  @moduledoc """
  Monster to defeat in the seventh room of the Priest course.

  ## Behavior

  - Spawns an Ancient Mummy at a random cell when the room starts.
  - When it dies, the guide announces it and the next room opens.
  - A course reset removes it.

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
    spawn: [%{name: "force_07mob", scope: :shared, unique_name: "force_07mob#pri"}]

  @map "force_5-1"
  @on_mob_dead "force_07mob#pri::OnMyMobDead"

  @impl true
  def on_event("OnEnable", ctx) do
    ctx
    |> donpcevent("Trocco#aco2::On07_Start")
    |> summon_mob(
      mob_id: 1522,
      map: @map,
      at: {Enum.random(160..188), Enum.random(9..42)},
      name: "Ancient Mummy",
      event: @on_mob_dead
    )
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnMyMobDead", ctx) do
    if mobcount(ctx, @map, @on_mob_dead) < 1 do
      ctx |> donpcevent("Trocco#aco2::On07_End") |> donpcevent("arena_aco2::OnReset_07")
    else
      ctx
    end
  end

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)
end
