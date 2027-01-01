defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl60.Minilover do
  @moduledoc """
  Minilover, guide and timekeeper of the level 60 Time Force Battle in the Izlude Arena.

  ## Behavior

  - Starts the 6-minute run and saves its start minute and second for the record.
  - Announces each room's objective, the doors that open and the time left every minute.
  - Ends the run when a minute check finds the stage empty.
  - Starts moving everyone out 5 seconds after the limit, repeating every second.
  - Resets the stage and reopens the waiting room 15 seconds after the limit.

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
    spawn: [
      %{
        map: "force_2-1",
        x: 99,
        y: 20,
        dir: 4,
        sprite: 124,
        name: "Minilover",
        scope: :shared,
        unique_name: "Minilover#arena"
      }
    ]

  @impl true
  def on_talk(ctx), do: ctx

  @impl true
  def on_event("OnStart", ctx) do
    ctx = initnpctimer(ctx)
    ctx = set_server_var(ctx, "arena_min60st", gettime(ctx, 2))
    set_server_var(ctx, "arena_sec60st", gettime(ctx, 1))
  end

  def on_event("OnTimer3000", ctx) do
    announce_stage(
      ctx,
      "Good day, my name is Minilover, the guide of Time Force Battle for lvl 60s!"
    )
  end

  def on_event("OnTimer4000", ctx),
    do: announce_stage(ctx, "Remember your right decision will save a lot of your time!")

  def on_event("OnTimer5000", ctx) do
    announce_stage(
      ctx,
      "In order to complete this battle course, you must start from the far left of this room to the clock wise direction. Please move to the far left side. You have 6 minutes from now."
    )
  end

  def on_event("OnTimer60000", ctx), do: check_remaining_time(ctx, "5 minutes")
  def on_event("OnTimer120000", ctx), do: check_remaining_time(ctx, "4 minutes")
  def on_event("OnTimer180000", ctx), do: check_remaining_time(ctx, "3 minutes")
  def on_event("OnTimer240000", ctx), do: check_remaining_time(ctx, "2 minutes")
  def on_event("OnTimer300000", ctx), do: check_remaining_time(ctx, "1 minute")

  def on_event("OnTimer360000", ctx),
    do: announce_stage(ctx, "Your time is over. I hope you had a good time~")

  def on_event("OnTimer365000", ctx), do: evacuate(ctx)
  def on_event("OnTimer366000", ctx), do: evacuate(ctx)
  def on_event("OnTimer367000", ctx), do: evacuate(ctx)
  def on_event("OnTimer368000", ctx), do: evacuate(ctx)
  def on_event("OnTimer369000", ctx), do: evacuate(ctx)
  def on_event("OnTimer370000", ctx), do: evacuate(ctx)
  def on_event("OnTimer371000", ctx), do: evacuate(ctx)
  def on_event("OnTimer372000", ctx), do: evacuate(ctx)
  def on_event("OnTimer373000", ctx), do: evacuate(ctx)
  def on_event("OnTimer374000", ctx), do: evacuate(ctx)

  def on_event("OnTimer375000", ctx) do
    ctx
    |> evacuate()
    |> donpcevent("Minilover#arena::OnFailClearStage")
  end

  def on_event("OnTimerOff", ctx), do: stopnpctimer(ctx)

  def on_event("OnFailClearStage", ctx) do
    ctx
    |> donpcevent("cast#60::OnTimeOver1")
    |> evacuate()
    |> donpcevent("Minilover#arena::OnTimerOff")
    |> donpcevent("arena#60::OnReset_All")
    |> donpcevent("alloff#60::OnEnable")
    |> donpcevent("Lv60 Waiting Room::OnStart")
  end

  def on_event("On01_Start", ctx) do
    announce_stage(
      ctx,
      "In order to clear this battle, you must kill at least 5 Goblins while dodging Rotar Zairos!"
    )
  end

  def on_event("On01_End", ctx), do: announce_stage(ctx, "A door to the north room has opened!")

  def on_event("On02_Start", ctx),
    do: announce_stage(ctx, "Escape to the north exit from the monsters!")

  def on_event("On02_End", ctx), do: announce_stage(ctx, "A door to the north room has opened!")

  def on_event("On03_Start", ctx),
    do: announce_stage(ctx, "In order to clear this battle, you must kill all Mantises!")

  def on_event("On03_End", ctx),
    do: announce_stage(ctx, "Clear! A door to the east room has opened!")

  def on_event("On04_Start", ctx) do
    announce_stage(
      ctx,
      "In order to clear this battle, you must kill all non-aggressive monsters while dodging aggressive monsters!"
    )
  end

  def on_event("On04_End", ctx), do: announce_stage(ctx, "A door to the east room has opened!")

  def on_event("On05_Start", ctx) do
    announce_stage(
      ctx,
      "In order to clear this battle, you must kill all monsters except Hydras and Kaphas!"
    )
  end

  def on_event("On05_End", ctx),
    do: announce_stage(ctx, "Clear! A door to the south room has opened!")

  def on_event("On06_Start", ctx) do
    announce_stage(
      ctx,
      "In order to clear this battle, you must kill all Miyabi Dolls and escape to the south exit!"
    )
  end

  def on_event("On06_End", ctx), do: announce_stage(ctx, "A door to the south room has opened!")

  def on_event("On07_Start", ctx),
    do: announce_stage(ctx, "In order to clear this battle, you must kill all monsters!")

  def on_event("On07_End", ctx),
    do: announce_stage(ctx, "Clear! A door to the west room has opened!")

  def on_event("On08_Start", ctx), do: announce_stage(ctx, "Please escape to the north exit!")

  def on_event("On09_Start", ctx),
    do: announce_stage(ctx, "In order to clear this battle, you must defeat a Goblin Leader!")

  def on_event("On09_End", ctx),
    do: announce_stage(ctx, "Boss Clear! - North exit has opened. Thank you.")

  defp check_remaining_time(ctx, time_left) do
    ctx =
      if getmapusers(ctx, "force_2-1") == 0 do
        donpcevent(ctx, "Minilover#arena::OnFailClearStage")
      else
        ctx
      end

    announce_stage(ctx, "Remaining Time : #{time_left} ")
  end

  defp evacuate(ctx), do: mapwarp(ctx, "force_2-1", "prt_are_in", 126, 139, 0, 0)

  defp announce_stage(ctx, text), do: mapannounce(ctx, "force_2-1", text, 0)
end
