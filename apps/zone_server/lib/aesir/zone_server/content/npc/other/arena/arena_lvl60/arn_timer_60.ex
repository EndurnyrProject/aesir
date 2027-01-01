defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl60.ArnTimer60 do
  @moduledoc """
  Limits how long the winner may stay in the level 60 reward room of the Izlude Arena.

  ## Behavior

  - Starts when the winner leaves the stage and announces the one minute limit.
  - After 60 seconds empties the reward room, resets the stage and reopens the waiting room.
  - Stops when the reward staff sends the winner out or the stage resets.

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
    spawn: [%{name: "", scope: :shared, unique_name: "#arn_timer_60"}]

  @impl true
  def on_talk(ctx), do: initnpctimer(ctx)

  @impl true
  def on_event("OnEnable", ctx), do: initnpctimer(ctx)

  def on_event("OnTimer2000", ctx) do
    announce_reward_area(
      ctx,
      "This broadcast informs you about the restriction for arena lvl 60s."
    )
  end

  def on_event("OnTimer3000", ctx) do
    announce_reward_area(
      ctx,
      "For a smooth game play, exit warp portal will be activated in 1 minute."
    )
  end

  def on_event("OnTimer4000", ctx) do
    announce_reward_area(
      ctx,
      "Please proceed your battle quickly as possible in order to avoid disadvantage. Thank you for your cooperation."
    )
  end

  def on_event("OnTimer60000", ctx) do
    ctx
    |> donpcevent("cast#60::OnTimeOver2")
    |> donpcevent("arn_warp_60::OnOut")
    |> donpcevent("#arn_timer_60::OnStop")
    |> donpcevent("alloff#60::OnEnable")
    |> donpcevent("Lv60 Waiting Room::OnStart")
  end

  def on_event("OnStop", ctx), do: stopnpctimer(ctx)

  defp announce_reward_area(ctx, text), do: mapannounce(ctx, "prt_are_in", text, 0, 0xFFCE00)
end
