defmodule Aesir.ZoneServer.Content.Npc.Warps.Dungeons.RaSan.Sanctuary01 do
  @moduledoc """
  Connects the Rachel Sanctuary floors.

  ## Behavior

  - Sends visitors at temple quest stage 21 to the quest map. Otherwise, each of three floors is equally likely.

  ## Credits

  - Original from rAthena, authors and contributors:
    - Playtester, $ephiroth and L0ne_W0lf

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "ra_san01",
        x: 139,
        y: 13,
        dir: 0,
        sprite: 45,
        name: "sanctuary01",
        scope: :shared,
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_talk(ctx) do
    if get_char_var(ctx, :ra_tem_q, 0) == 21 do
      warp(ctx, "que_san04", 119, 110)
    else
      case :rand.uniform(3) do
        1 -> warp(ctx, "ra_san04", 119, 110)
        2 -> warp(ctx, "ra_san02", 213, 275)
        3 -> warp(ctx, "ra_san03", 119, 283)
      end
    end
  end
end
