defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.TroccoAco2 do
  @moduledoc """
  Trocco, unseen host and timekeeper of the Acolyte Arena course for Priests and Monks.

  ## Behavior

  - Starts the 8-minute run and saves its start time for the record.
  - Announces each room's objective, the exits that open and the time left every minute.
  - Ends the run when a minute check finds the stage empty.
  - Starts moving everyone out 5 seconds after the limit, repeating every second.
  - Stops the run and reopens the waiting room 15 seconds after the limit. Monsters and gates
    stay as they are until the next run starts.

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
    spawn: [%{name: "Trocco", scope: :shared, unique_name: "Trocco#aco2"}]

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)

  @impl true
  def on_event("OnEnable", ctx),
    do: ctx |> initnpctimer() |> set_server_temp_var("arn_1", gettimetick(ctx, 2))

  def on_event("OnTimer2000", ctx) do
    announce_stage(
      ctx,
      "Good day! I am Trocco, your host for the Acolyte Class Time Force Battle!"
    )
  end

  def on_event("OnTimer3000", ctx) do
    announce_stage(
      ctx,
      "Make your decisions carefully. Here, the right choices make the difference between victory and defeat!"
    )
  end

  def on_event("OnTimer4000", ctx) do
    announce_stage(
      ctx,
      "You now have 8 minutes to complete this challenge. Enter the Left Entrance now to begin. Remember that you will be traveling clockwise as you clear the stages."
    )
  end

  def on_event("OnTimer60000", ctx), do: check_remaining_time(ctx, "7 Minutes")
  def on_event("OnTimer120000", ctx), do: check_remaining_time(ctx, "6 Minutes")
  def on_event("OnTimer180000", ctx), do: check_remaining_time(ctx, "5 Minutes")
  def on_event("OnTimer240000", ctx), do: check_remaining_time(ctx, "4 Minutes")
  def on_event("OnTimer300000", ctx), do: check_remaining_time(ctx, "3 Minutes")
  def on_event("OnTimer360000", ctx), do: check_remaining_time(ctx, "2 Minutes")
  def on_event("OnTimer420000", ctx), do: check_remaining_time(ctx, "1 Minute")

  def on_event("OnTimer480000", ctx),
    do: announce_stage(ctx, "Time's up! I hope you had fun!")

  def on_event("OnTimer485000", ctx), do: eject_players(ctx)
  def on_event("OnTimer486000", ctx), do: eject_players(ctx)
  def on_event("OnTimer487000", ctx), do: eject_players(ctx)
  def on_event("OnTimer488000", ctx), do: eject_players(ctx)
  def on_event("OnTimer489000", ctx), do: eject_players(ctx)
  def on_event("OnTimer490000", ctx), do: eject_players(ctx)
  def on_event("OnTimer491000", ctx), do: eject_players(ctx)
  def on_event("OnTimer492000", ctx), do: eject_players(ctx)
  def on_event("OnTimer493000", ctx), do: eject_players(ctx)
  def on_event("OnTimer494000", ctx), do: eject_players(ctx)

  def on_event("OnTimer495000", ctx),
    do: ctx |> eject_players() |> donpcevent("Trocco#aco2::OnFailClearStage")

  def on_event("OnTimerOff", ctx), do: stopnpctimer(ctx)

  def on_event("OnFailClearStage", ctx) do
    ctx
    |> eject_players()
    |> donpcevent("Trocco#aco2::OnTimerOff")
    |> donpcevent("Acolyte Waiting Room::OnStart")
  end

  def on_event("On01_Start", ctx), do: announce_stage(ctx, "Objective: Kill all Zombies!")
  def on_event("On01_End", ctx), do: announce_stage(ctx, "The North Exit has opened!")
  def on_event("On02_Start", ctx), do: announce_stage(ctx, "Objective: Defeat all monsters!")
  def on_event("On02_End", ctx), do: announce_stage(ctx, "The North Exit has opened!")
  def on_event("On03_Start", ctx), do: announce_stage(ctx, "Objective: Destroy all Red Plants!")
  def on_event("On03_End", ctx), do: announce_stage(ctx, "The East Exit has opened!")
  def on_event("On04_Start", ctx), do: announce_stage(ctx, "Objective: Obliterate every monster!")
  def on_event("On04_End", ctx), do: announce_stage(ctx, "The East Exit has opened!")
  def on_event("On05_Start", ctx), do: announce_stage(ctx, "Objective: Defeat Gargoyle!")
  def on_event("On05_End", ctx), do: announce_stage(ctx, "The South Exit has opened!")
  def on_event("On06_Start", ctx), do: announce_stage(ctx, "Objective: Kill all Khalitzburgs!")
  def on_event("On06_End", ctx), do: announce_stage(ctx, "The South Exit has opened!")
  def on_event("On07_Start", ctx), do: announce_stage(ctx, "Objective: Kill 1 Ancient Mummy!")
  def on_event("On07_End", ctx), do: announce_stage(ctx, "The West Exit has opened!")

  def on_event("On08_Start", ctx) do
    announce_stage(
      ctx,
      "The time has come for the Boss Battle. Please move north into the next room..."
    )
  end

  def on_event("On09_Start", ctx), do: announce_stage(ctx, "Objective: Defeat the Boss Monster!")

  def on_event("On09_End", ctx),
    do: announce_stage(ctx, "Boss Cleared! The North Exit has opened! Thank you.")

  defp check_remaining_time(ctx, time_left) do
    ctx =
      if getmapusers(ctx, "force_5-1") == 0 do
        donpcevent(ctx, "Trocco#aco2::OnFailClearStage")
      else
        ctx
      end

    announce_stage(ctx, "Time left: #{time_left}")
  end

  defp eject_players(ctx), do: mapwarp(ctx, "force_5-1", "prt_are_in", 177, 86)

  defp announce_stage(ctx, text), do: mapannounce(ctx, "force_5-1", text, 9)
end
