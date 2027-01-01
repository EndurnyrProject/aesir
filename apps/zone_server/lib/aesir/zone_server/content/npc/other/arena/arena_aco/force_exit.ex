defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.ForceExit do
  @moduledoc """
  Shared finish trigger for both Acolyte Arena tracks.

  ## Behavior

  - Stops both course timers, starts the reward room timer, then warps everyone
    out of the arena to claim their rewards.

  ## Credits

  - Original from rAthena, authors and contributors:
    - L0ne_W0lf
    - Kisuka
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_aco.txt
  - LLM-assisted Elixir refactor
  - The original exit called only `Trocco#aco1::OnTimerOff`. Also call
    `Trocco#aco2::OnTimerOff` so the Priest run cannot time out while rewards
    are being claimed.
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "force_5-1",
        x: 99,
        y: 124,
        dir: 0,
        sprite: 45,
        name: "force_exit",
        scope: :shared,
        unique_name: "force_exit#aco",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx) do
    ctx
    |> donpcevent("Trocco#aco1::OnTimerOff")
    |> donpcevent("Trocco#aco2::OnTimerOff")
    |> donpcevent("#arn_timer_aco::OnEnable")
    |> mapwarp("force_5-1", "prt_are_in", 21, 35)
  end

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)
end
