defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.ArnWarpPt do
  @moduledoc """
  Empties the Party Arena reward room.

  ## Behavior

  - Returns everyone still in the room to the Arena lobby when its time limit ends.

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

  use Aesir.ZoneServer.Npc, scope: :shared, spawn: [%{name: "arn_warp_pt", scope: :shared}]

  @impl true
  def on_talk(ctx), do: on_event("OnOut", ctx)

  @impl true
  def on_event("OnOut", ctx),
    do: areawarp(ctx, "prt_are_in", 66, 143, 81, 126, "arena_room", 100, 75)
end
