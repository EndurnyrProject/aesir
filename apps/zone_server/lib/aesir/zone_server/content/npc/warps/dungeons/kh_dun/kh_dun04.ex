defmodule Aesir.ZoneServer.Content.Npc.Warps.Dungeons.KhDun.KhDun04 do
  @moduledoc """
  Random exit from the second floor of the Kiel Dungeon.

  ## Behavior

  Warps the player to one of two equally likely destinations on the first floor.

  ## Credits

  - Original from rAthena, authors and contributors
    - Lost Kakashi
    - Playtester
    - L0ne_W0lf

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "kh_dun02",
        x: 43,
        y: 195,
        dir: 0,
        sprite: 45,
        name: "kh_dun04",
        scope: :shared,
        trigger: {1, 1}
      }
    ]

  @destinations {{41, 206}, {32, 199}}

  @impl true
  def on_event("OnTouch_", ctx), do: on_talk(ctx)

  @impl true
  def on_talk(ctx) do
    {x, y} = elem(@destinations, Enum.random(1..2) - 1)
    warp(ctx, "kh_dun01", x, y)
  end
end
