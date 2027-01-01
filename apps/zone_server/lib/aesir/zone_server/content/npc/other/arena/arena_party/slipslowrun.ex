defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.Slipslowrun do
  @moduledoc """
  Slipslowrun, who guides the Party Arena battle and keeps its time.

  ## Behavior

  - Starts the ten-minute battle, records its start time and announces the time left.
  - Announces each gate that opens.
  - Ends the battle early when a minute mark finds the map empty.
  - When the time is over, moves the party to the staff who sees off failures, resets the
    stage and reopens the waiting room.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - Samuray22
    - Inkfish
    - L0ne_w0lf
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_party.txt
  - LLM-assisted Elixir refactor
  - Fixed the reset after a failure: the original fires `alloff#party::OnInit`, an NPC that
    does not exist. The stage is cleared by `alloff#pt::OnEnable`, which the party's other
    reset paths fire, as every level stage does at this point of its failure path.
  - Fixed clicking the guide: the original has no `end` before `OnStart`, so a click restarted
    the ten minutes and the recorded start time. The four level stage guides all end there.
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "force_1-2",
        x: 99,
        y: 31,
        dir: 4,
        sprite: 124,
        name: "Slipslowrun",
        scope: :shared,
        unique_name: "Slipslowrun#party"
      }
    ]

  @impl true
  def on_talk(ctx), do: ctx

  @impl true
  def on_event("OnStart", ctx) do
    ctx
    |> initnpctimer()
    |> set_server_var("arena_minptst", gettime(ctx, 2))
    |> set_server_var("arena_secptst", gettime(ctx, 1))
  end

  def on_event("OnTimer2000", ctx) do
    announce(
      ctx,
      "Good day, my name is Slipslowrun! I am here to assist you in the party arena battles!"
    )
  end

  def on_event("OnTimer3000", ctx),
    do: announce(ctx, "The goal of the party arena is eliminating every monster in each room.")

  def on_event("OnTimer4000", ctx) do
    announce(
      ctx,
      "There is no order to enter one among 3 rooms at 3 direction. But remember you will eliminate all monsters in a room in order to procceed to the next step."
    )
  end

  def on_event("OnTimer5000", ctx),
    do: announce(ctx, "You have 10 minutes from now. I expect you will do your best! ")

  def on_event("OnTimer60000", ctx), do: time_left(ctx, "9 minutes")
  def on_event("OnTimer120000", ctx), do: time_left(ctx, "8 minutes")
  def on_event("OnTimer180000", ctx), do: time_left(ctx, "7 minutes")
  def on_event("OnTimer240000", ctx), do: time_left(ctx, "6 minutes")
  def on_event("OnTimer300000", ctx), do: time_left(ctx, "5 minutes")
  def on_event("OnTimer360000", ctx), do: time_left(ctx, "4 minutes")
  def on_event("OnTimer420000", ctx), do: time_left(ctx, "3 minutes")
  def on_event("OnTimer480000", ctx), do: time_left(ctx, "2 minutes")
  def on_event("OnTimer540000", ctx), do: time_left(ctx, "1 minute")

  def on_event("OnTimer600000", ctx) do
    announce(
      ctx,
      "Time is over! Please make sure you do not leave anything behind you before you leave ."
    )
  end

  def on_event("OnTimer605000", ctx),
    do: ctx |> donpcevent("arena_p::OnReset") |> eject_players()

  def on_event("OnTimer606000", ctx), do: eject_players(ctx)
  def on_event("OnTimer607000", ctx), do: eject_players(ctx)
  def on_event("OnTimer608000", ctx), do: eject_players(ctx)
  def on_event("OnTimer609000", ctx), do: eject_players(ctx)
  def on_event("OnTimer610000", ctx), do: eject_players(ctx)
  def on_event("OnTimer611000", ctx), do: eject_players(ctx)
  def on_event("OnTimer612000", ctx), do: eject_players(ctx)
  def on_event("OnTimer613000", ctx), do: eject_players(ctx)

  def on_event("OnTimer614000", ctx),
    do: ctx |> eject_players() |> donpcevent("Slipslowrun#party::OnFail")

  def on_event("OnFail", ctx) do
    ctx
    |> donpcevent("Slipslowrun#party::OnTimerOff")
    |> eject_players()
    |> donpcevent("arena_p::OnReset")
    |> donpcevent("alloff#pt::OnEnable")
    |> donpcevent("Ponox::OnStart")
  end

  def on_event("OnTimerOff", ctx), do: stopnpctimer(ctx)
  def on_event("On01_End", ctx), do: announce(ctx, "A door to the east room has opened!")
  def on_event("On02_End", ctx), do: announce(ctx, "A door to the west room has opened!")
  def on_event("On03_End", ctx), do: announce(ctx, "A door to the south room has opened!")

  def on_event("On04_Start", ctx),
    do: announce(ctx, "A door to the 4th room at the east has opened!")

  def on_event("On04_End1", ctx) do
    announce(
      ctx,
      "A warp portal at the west has opened! Please clear the 5th room at the end of the west hall! "
    )
  end

  def on_event("On04_End2", ctx),
    do: announce(ctx, "A warp portal at the west north room has opened! ")

  def on_event("On05_End1", ctx), do: announce(ctx, "A door to the east room has opened~")
  def on_event("On05_End2", ctx), do: announce(ctx, "A door to the north room has opened~")
  def on_event("On06_End", ctx), do: announce(ctx, "A door to the east room has opened~")
  def on_event("On07_End", ctx), do: announce(ctx, "A door at the north has opened~")
  def on_event("On08_End", ctx), do: announce(ctx, "A door to the west hall has opened~")
  def on_event("On09_End", ctx), do: announce(ctx, "A west exit has opened!")

  def on_event("On10_End", ctx),
    do: announce(ctx, "Boss stage cleared! An exit at the east has opened! Thank you.")

  defp announce(ctx, text), do: mapannounce(ctx, "force_1-2", text, 0)

  defp time_left(ctx, time) do
    ctx =
      if getmapusers(ctx, "force_1-2") == 0 do
        donpcevent(ctx, "Slipslowrun#party::OnFail")
      else
        ctx
      end

    announce(ctx, "Remaining Time : #{time} ")
  end

  defp eject_players(ctx), do: mapwarp(ctx, "force_1-2", "prt_are_in", 177, 138)
end
