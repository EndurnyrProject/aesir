defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl80.Octus do
  @moduledoc """
  Octus, guide and timekeeper of the level 80 Time Force Battle in the Izlude Arena.

  ## Behavior

  - Starts the 8-minute run and saves its start minute and second for the record.
  - Announces each room's objective, the doors that open and the time left every minute.
  - Ends the run when a minute check finds the stage empty.
  - Starts moving everyone out 5 seconds after the limit, repeating every second.
  - Resets the stage and reopens the waiting room 15 seconds after the limit.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - Samuray22
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl80.txt
  - LLM-assisted Elixir refactor
  - Kept the original introduction, which promises 7 minutes although the run lasts 8
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "force_4-1",
        x: 99,
        y: 20,
        dir: 4,
        sprite: 124,
        name: "Octus",
        scope: :shared,
        unique_name: "Octus#arena"
      }
    ]

  @impl true
  def on_talk(ctx), do: ctx

  @impl true
  def on_event("OnStart", ctx) do
    ctx = initnpctimer(ctx)
    ctx = set_server_var(ctx, "arena_min80st", gettime(ctx, 2))
    set_server_var(ctx, "arena_sec80st", gettime(ctx, 1))
  end

  def on_event("OnTimer3000", ctx) do
    announce_stage(ctx, "Good day, my name is Octus, the guide of Time Force Battle for lvl 80s!")
  end

  def on_event("OnTimer4000", ctx),
    do: announce_stage(ctx, "Remember your right decision will save a lot of your time!")

  def on_event("OnTimer8000", ctx) do
    announce_stage(
      ctx,
      "In order to complete this battle course, you must start from the far left of this room to the clock wise direction. Please move to the far left side. You have 7 minutes from now."
    )
  end

  def on_event("OnTimer60000", ctx), do: check_remaining_time(ctx, "7 minutes")
  def on_event("OnTimer120000", ctx), do: check_remaining_time(ctx, "6 minutes")
  def on_event("OnTimer180000", ctx), do: check_remaining_time(ctx, "5 minutes")
  def on_event("OnTimer240000", ctx), do: check_remaining_time(ctx, "4 minutes")
  def on_event("OnTimer300000", ctx), do: check_remaining_time(ctx, "3 minutes")
  def on_event("OnTimer360000", ctx), do: check_remaining_time(ctx, "2 minutes")
  def on_event("OnTimer420000", ctx), do: check_remaining_time(ctx, "1 minute")

  def on_event("OnTimer480000", ctx),
    do: announce_stage(ctx, "Your time is over. I hope you had a good time~")

  def on_event("OnTimer485000", ctx), do: evacuate(ctx)
  def on_event("OnTimer486000", ctx), do: evacuate(ctx)
  def on_event("OnTimer487000", ctx), do: evacuate(ctx)
  def on_event("OnTimer488000", ctx), do: evacuate(ctx)
  def on_event("OnTimer489000", ctx), do: evacuate(ctx)
  def on_event("OnTimer490000", ctx), do: evacuate(ctx)
  def on_event("OnTimer491000", ctx), do: evacuate(ctx)
  def on_event("OnTimer492000", ctx), do: evacuate(ctx)
  def on_event("OnTimer493000", ctx), do: evacuate(ctx)
  def on_event("OnTimer494000", ctx), do: evacuate(ctx)

  def on_event("OnTimer495000", ctx) do
    ctx
    |> evacuate()
    |> donpcevent("Octus#arena::OnFailClearStage")
  end

  def on_event("OnTimerOff", ctx), do: stopnpctimer(ctx)

  def on_event("OnFailClearStage", ctx) do
    ctx
    |> donpcevent("cast#80::OnTimeOver1")
    |> evacuate()
    |> donpcevent("Octus#arena::OnTimerOff")
    |> donpcevent("arena#80::OnReset_All")
    |> donpcevent("alloff#80::OnEnable")
    |> donpcevent("Lv80 Waiting Room::OnStart")
  end

  def on_event("On01_Start", ctx),
    do: announce_stage(ctx, "In order to clear this battle, you must kill all Nightmares!")

  def on_event("On01_End", ctx), do: announce_stage(ctx, "A door to the north room has opened!")

  def on_event("On02_Start", ctx),
    do: announce_stage(ctx, "In order to clear this battle, you must kill all monsters!")

  def on_event("On02_End", ctx), do: announce_stage(ctx, "A door to the north room has opened!")

  def on_event("On03_Start", ctx),
    do: announce_stage(ctx, "In order to clear this battle, you must kill all Assaulters!")

  def on_event("On03_End", ctx),
    do: announce_stage(ctx, "Clear! A door to the east room has opened!")

  def on_event("On04_Start", ctx),
    do: announce_stage(ctx, "In order to clear this battle, you must kill all Nine Tails!")

  def on_event("On04_End", ctx), do: announce_stage(ctx, "A door to the east room has opened!")

  def on_event("On05_Start", ctx),
    do: announce_stage(ctx, "In order to clear this battle, you must kill all Walking Petites!")

  def on_event("On05_End", ctx),
    do: announce_stage(ctx, "Clear! A door to the south room has opened!")

  def on_event("On06_Start", ctx),
    do: announce_stage(ctx, "In order to clear this battle, kill all monsters in this room!")

  def on_event("On06_End", ctx), do: announce_stage(ctx, "A door to the south room has opened!")

  def on_event("On07_Start", ctx) do
    announce_stage(ctx, "In order to clear this battle, kill all Fur-Seals while dodging Mermen!")
  end

  def on_event("On07_End", ctx),
    do: announce_stage(ctx, "Clear! A door to the west room has opened!")

  def on_event("On08_Start", ctx), do: announce_stage(ctx, "Please escape to the north exit!")

  def on_event("On09_Start", ctx),
    do: announce_stage(ctx, "In order to clear this battle, you must defeat an Ancient Mummy!")

  def on_event("On09_End", ctx),
    do: announce_stage(ctx, "Boss Clear! - A door at the north has opened. Thank you. ")

  defp check_remaining_time(ctx, time_left) do
    ctx =
      if getmapusers(ctx, "force_4-1") == 0 do
        donpcevent(ctx, "Octus#arena::OnFailClearStage")
      else
        ctx
      end

    announce_stage(ctx, "Remaining Time : #{time_left} ")
  end

  defp evacuate(ctx), do: mapwarp(ctx, "force_4-1", "prt_are_in", 178, 190, 0, 0)

  defp announce_stage(ctx, text), do: mapannounce(ctx, "force_4-1", text, 0)
end
