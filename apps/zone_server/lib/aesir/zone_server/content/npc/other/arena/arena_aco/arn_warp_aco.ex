defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.ArnWarpAco do
  @moduledoc """
  Exit warp of the Acolyte Arena reward room.

  ## Behavior

  - Stays closed until the reward room's time limit ends.
  - Sends the player it catches to the Arena lobby, then closes again.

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
    spawn: [
      %{
        map: "prt_are_in",
        x: 22,
        y: 29,
        dir: 0,
        sprite: -1,
        name: "arn_warp_aco",
        scope: :shared,
        trigger: {20, 20}
      }
    ]

  @impl true
  def on_talk(ctx), do: on_event("OnInit", ctx)

  @impl true
  def on_event("OnInit", ctx), do: disablenpc(ctx, "arn_warp_aco")
  def on_event("OnOut", ctx), do: enablenpc(ctx, "arn_warp_aco")
  def on_event("OnHide", ctx), do: disablenpc(ctx, "arn_warp_aco")

  def on_event("OnTouch_", ctx),
    do: ctx |> warp("arena_room", 100, 75) |> donpcevent("arn_warp_aco::OnHide")
end
