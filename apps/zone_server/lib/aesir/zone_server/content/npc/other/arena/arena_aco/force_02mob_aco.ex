defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Force02mobAco do
  @moduledoc """
  Monsters to defeat in the second room of the Acolyte course.

  ## Behavior

  - Spawns 20 Drops when the room starts.
  - When 10 of them are dead, the guide announces it and the next room opens, once per run.
  - Opening the next room or a course reset removes the ones still alive.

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
    spawn: [%{name: "force_02mob", scope: :shared, unique_name: "force_02mob#aco"}]

  @map "force_5-1"
  @on_mob_dead "force_02mob#aco::OnMyMobDead"

  @impl true
  def on_event("OnEnable", ctx) do
    ctx
    |> donpcevent("Trocco#aco1::On02_Start")
    |> summon_mob_area(
      mob_id: 1572,
      map: @map,
      area: {22, 69, 29, 130},
      amount: 20,
      name: "Drops",
      event: @on_mob_dead
    )
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, @map, @on_mob_dead)

  def on_event("OnMyMobDead", ctx) do
    if mobcount(ctx, @map, @on_mob_dead) < 11 and get_server_temp_var(ctx, "drop_gate", 0) == 0 do
      ctx
      |> set_server_temp_var("drop_gate", 1)
      |> donpcevent("Trocco#aco1::On02_End")
      |> donpcevent("arena_aco1::OnReset_02")
    else
      ctx
    end
  end

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)
end
