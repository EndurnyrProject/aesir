defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.TimerAco2 do
  @moduledoc """
  Spare timer of the Acolyte Arena. No script starts it, and it has nothing to run when it
  ticks.

  ## Credits

  - Original from rAthena, authors and Contributors
    - L0ne_W0lf
    - Kisuka
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_aco.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc, scope: :shared, spawn: [%{name: "timer_aco2", scope: :shared}]

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)

  @impl true
  def on_event("OnEnable", ctx), do: initnpctimer(ctx)
  def on_event("OnStop", ctx), do: stopnpctimer(ctx)
end
