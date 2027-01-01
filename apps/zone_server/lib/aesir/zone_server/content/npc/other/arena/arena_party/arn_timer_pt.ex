defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.ArnTimerPt do
  @moduledoc """
  Time limit of the Party Arena reward room.

  ## Behavior

  - Warns the room that it closes one minute after a player arrives.
  - When the minute ends, sends everyone to the Arena lobby, resets the stage and reopens
    the waiting room.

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
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "", scope: :shared, unique_name: "#arn_timer_pt"}]

  @impl true
  def on_talk(ctx), do: on_event("OnEnter", ctx)

  @impl true
  def on_event("OnEnter", ctx), do: initnpctimer(ctx)

  def on_event("OnTimer2000", ctx),
    do: announce(ctx, "This broadcast informs you about the restriction for party arena.")

  def on_event("OnTimer3000", ctx),
    do: announce(ctx, "For a smooth game play, exit warp portal will be activated in 1 minute.")

  def on_event("OnTimer4000", ctx) do
    announce(
      ctx,
      "Please proceed your battle quickly as possible in order to avoid disadvantage. Thank you for your cooperation."
    )
  end

  def on_event("OnTimer60000", ctx) do
    ctx
    |> donpcevent("cast#pt::OnTimeOver2")
    |> donpcevent("arn_warp_pt::OnOut")
    |> donpcevent("#arn_timer_pt::OnStop")
    |> donpcevent("alloff#pt::OnEnable")
    |> donpcevent("Ponox::OnStart")
  end

  def on_event("OnStop", ctx), do: stopnpctimer(ctx)

  defp announce(ctx, text), do: mapannounce(ctx, "prt_are_in", text, 0, 0xFFCE00)
end
