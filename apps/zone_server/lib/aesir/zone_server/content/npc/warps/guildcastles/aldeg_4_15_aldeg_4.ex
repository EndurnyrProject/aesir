defmodule Aesir.ZoneServer.Content.Npc.Warps.Guildcastles.Aldeg415Aldeg4 do
  @moduledoc """
  Teleports visitors within the fourth Aldebaran castle.

  ## Behavior

  - Rolls five outcomes for four landing points. The third landing point has twice the chance of each other one.

  ## Credits

  - Original from rAthena, authors and contributors:
    - Athena, Lupus, Yor, Skotlex, L0ne_W0lf, Gepard, Masao and Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "aldeg_cas04",
        x: 132,
        y: 231,
        dir: 0,
        sprite: 45,
        name: "aldeg-4-15_aldeg-4-",
        scope: :shared,
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx), do: on_talk(ctx)

  @impl true
  def on_talk(ctx) do
    case :rand.uniform(5) do
      1 -> warp(ctx, "aldeg_cas04", 152, 210)
      2 -> warp(ctx, "aldeg_cas04", 111, 210)
      roll when roll in [3, 4] -> warp(ctx, "aldeg_cas04", 129, 212)
      5 -> warp(ctx, "aldeg_cas04", 14, 196)
    end
  end
end
