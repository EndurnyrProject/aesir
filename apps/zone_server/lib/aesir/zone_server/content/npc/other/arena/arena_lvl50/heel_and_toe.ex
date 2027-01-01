defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl50.HeelAndToe do
  @moduledoc """
  Heel and Toe, guide and timekeeper of the level 50 Time Force Battle in the Izlude Arena.

  ## Behavior

  - Starts the 5-minute run and saves its start minute and second for the record.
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

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl50.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "force_1-1",
        x: 99,
        y: 20,
        dir: 4,
        sprite: 124,
        name: "Heel and Toe",
        scope: :shared,
        unique_name: "Heel and Toe#arena"
      }
    ]

  @impl true
  def on_talk(ctx), do: ctx

  @impl true
  def on_event("OnStart", ctx) do
    ctx = initnpctimer(ctx)
    ctx = set_server_var(ctx, "arena_min50st", gettime(ctx, 2))
    set_server_var(ctx, "arena_sec50st", gettime(ctx, 1))
  end

  def on_event("OnTimer3000", ctx) do
    announce_stage(
      ctx,
      "Good day, my name is Heel and Toe, the guide of Time Force Battle for lvl 50s!"
    )
  end

  def on_event("OnTimer4000", ctx),
    do: announce_stage(ctx, "Remember your right decision will save a lot of your time!")

  def on_event("OnTimer5000", ctx) do
    announce_stage(
      ctx,
      "In order to complete this battle course, you must start from the far left of this room to the clock wise direction. Please move to the far left side. You have 5 minutes from now."
    )
  end

  def on_event("OnTimer60000", ctx), do: check_remaining_time(ctx, "4 minutes")
  def on_event("OnTimer120000", ctx), do: check_remaining_time(ctx, "3 minutes")
  def on_event("OnTimer180000", ctx), do: check_remaining_time(ctx, "2 minutes")
  def on_event("OnTimer240000", ctx), do: check_remaining_time(ctx, "1 minute")

  def on_event("OnTimer300000", ctx),
    do: announce_stage(ctx, "Your time is over. I hope you had a good time~")

  def on_event("OnTimer305000", ctx), do: evacuate(ctx)
  def on_event("OnTimer306000", ctx), do: evacuate(ctx)
  def on_event("OnTimer307000", ctx), do: evacuate(ctx)
  def on_event("OnTimer308000", ctx), do: evacuate(ctx)
  def on_event("OnTimer309000", ctx), do: evacuate(ctx)
  def on_event("OnTimer310000", ctx), do: evacuate(ctx)
  def on_event("OnTimer311000", ctx), do: evacuate(ctx)
  def on_event("OnTimer312000", ctx), do: evacuate(ctx)
  def on_event("OnTimer313000", ctx), do: evacuate(ctx)
  def on_event("OnTimer314000", ctx), do: evacuate(ctx)

  def on_event("OnTimer315000", ctx) do
    ctx
    |> evacuate()
    |> donpcevent("Heel and Toe#arena::OnFailClearStage")
  end

  def on_event("OnTimerOff", ctx), do: stopnpctimer(ctx)

  def on_event("OnFailClearStage", ctx) do
    ctx
    |> donpcevent("cast#50::OnTimeOver1")
    |> evacuate()
    |> donpcevent("Heel and Toe#arena::OnTimerOff")
    |> donpcevent("arena#50::OnReset_All")
    |> donpcevent("alloff#50::OnEnable")
    |> donpcevent("Lv50 Waiting Room::OnStart")
  end

  def on_event("On01_Start", ctx),
    do: announce_stage(ctx, "In order to clear this battle, you must kill all Smokies!")

  def on_event("On01_End", ctx), do: announce_stage(ctx, "A door to the north room has opened!")

  def on_event("On02_Start", ctx),
    do: announce_stage(ctx, "Please escape to the door from monsters!")

  def on_event("On02_End", ctx), do: announce_stage(ctx, "A door to the north room has opened!")

  def on_event("On03_Start", ctx),
    do: announce_stage(ctx, "In order to clear this battle, you must kill all Karakasa!")

  def on_event("On03_End", ctx),
    do: announce_stage(ctx, "Clear! A door to the east room has opened!")

  def on_event("On04_Start", ctx) do
    announce_stage(
      ctx,
      "In order to clear this battle, you must kill all Kobolds and escape to the east room!"
    )
  end

  def on_event("On04_End", ctx), do: announce_stage(ctx, "A door to the east room has opened!")

  def on_event("On05_Start", ctx) do
    announce_stage(
      ctx,
      "In order to clear this battle, you must kill all monsters except obstructor monsters!"
    )
  end

  def on_event("On05_End", ctx),
    do: announce_stage(ctx, "Clear! A door to the south room has opened!")

  def on_event("On06_Start", ctx) do
    announce_stage(
      ctx,
      "In order to clear this battle, you must kill all Drops and escape to the south room!"
    )
  end

  def on_event("On06_End", ctx), do: announce_stage(ctx, "A door to the south room has opened!")

  def on_event("On07_Start", ctx) do
    announce_stage(
      ctx,
      "In order to clear this battle, you must get rid of a Red Plant in the center of this room while dodging attacks from Hydras!"
    )
  end

  def on_event("On07_End", ctx),
    do: announce_stage(ctx, "Clear! A door to the west room has opened!")

  def on_event("On08_Start", ctx), do: announce_stage(ctx, "Please escape to the north exit!")

  def on_event("On09_Start", ctx),
    do: announce_stage(ctx, "In order to clear this battle, you must defeat a Vocal!")

  def on_event("On09_End", ctx),
    do: announce_stage(ctx, "Boss Clear! - A door at the north has opened. Thank you. ")

  defp check_remaining_time(ctx, time_left) do
    ctx =
      if getmapusers(ctx, "force_1-1") == 0 do
        donpcevent(ctx, "Heel and Toe#arena::OnFailClearStage")
      else
        ctx
      end

    announce_stage(ctx, "Remaining Time : #{time_left} ")
  end

  defp evacuate(ctx), do: mapwarp(ctx, "force_1-1", "prt_are_in", 126, 190, 0, 0)

  defp announce_stage(ctx, text), do: mapannounce(ctx, "force_1-1", text, 0)
end
