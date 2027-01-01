defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.ArnTimerAco do
  @moduledoc """
  Limits how long the winner may stay in the reward room of the Acolyte Arena.

  ## Behavior

  - Starts when the winner leaves the course and announces the 1-minute limit.
  - After 60 seconds opens the exit warp and the waiting room for the next challenger.
  - Stops when the reward staff sends the winner out or the course resets.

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
    spawn: [%{name: "", scope: :shared, unique_name: "#arn_timer_aco"}]

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)

  @impl true
  def on_event("OnEnable", ctx), do: initnpctimer(ctx)

  def on_event("OnTimer2000", ctx) do
    announce_reward_area(
      ctx,
      "This broadcast is to inform you about the Acolyte Class Arena."
    )
  end

  def on_event("OnTimer3000", ctx) do
    announce_reward_area(
      ctx,
      "For smoother game play, the Warp Portal in the Final Waiting Room will activate in 1 minute."
    )
  end

  def on_event("OnTimer4000", ctx), do: announce_reward_area(ctx, "Thank you.")

  def on_event("OnTimer60000", ctx) do
    ctx
    |> donpcevent("arn_warp_aco::OnOut")
    |> donpcevent("#arn_timer_aco::OnStop")
    |> donpcevent("Acolyte Waiting Room::OnStart")
  end

  def on_event("OnStop", ctx), do: stopnpctimer(ctx)

  defp announce_reward_area(ctx, text), do: mapannounce(ctx, "prt_are_in", text, 1, "0xFFCE00")
end
