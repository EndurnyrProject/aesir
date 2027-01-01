defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.Force09Exit do
  @moduledoc """
  Exit portal of the Party Arena stage.

  ## Behavior

  - Stamps the clear time each time a player leaves, so the last one out sets the party's time.
  - Sends the player to the staff who rewards clears and starts that room's one-minute limit.
  - Clears the remaining monsters and stops the battle timer.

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
    spawn: [
      %{
        map: "force_1-2",
        x: 95,
        y: 187,
        dir: 0,
        sprite: 45,
        name: "force_09_exit",
        scope: :shared,
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)

  @impl true
  def on_event("OnTouch_", ctx) do
    ctx
    |> set_server_var("arena_minptend", gettime(ctx, 2))
    |> set_server_var("arena_secptend", gettime(ctx, 1))
    |> warp("prt_are_in", 73, 139)
    |> donpcevent("#arn_timer_pt::OnEnter")
    |> donpcevent("arena_p::OnReset")
    |> donpcevent("Slipslowrun#party::OnTimerOff")
  end
end
