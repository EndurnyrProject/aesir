defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl60.ArnWarp60 do
  @moduledoc """
  Empties the level 60 reward room of the Izlude Arena.

  ## Behavior

  - Warps everyone in the room to the arena lobby when the reward timer runs out.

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

  use Aesir.ZoneServer.Npc, scope: :shared, spawn: [%{name: "arn_warp_60", scope: :shared}]

  @impl true
  def on_talk(ctx), do: empty_reward_room(ctx)

  @impl true
  def on_event("OnOut", ctx), do: empty_reward_room(ctx)

  defp empty_reward_room(ctx) do
    areawarp(ctx, "prt_are_in", 14, 143, 29, 126, "arena_room", 100, 75)
  end
end
