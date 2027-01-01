defmodule Aesir.ZoneServer.Content.Npc.Warps.Cities.Umbala.UmShaman11 do
  @moduledoc """
  Quest-gated entrance to the Umbala shaman’s hut.

  ## Behavior

  Lets players enter after they reach the required stage of the Umbala quest.

  ## Credits

  - Original from rAthena, authors and contributors
    - Darkchild
    - Athena
    - Akaru
    - Nana
    - L0nE_W0lf

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "umbala",
        x: 220,
        y: 189,
        dir: 0,
        sprite: 45,
        name: "um_shaman1-1",
        scope: :shared,
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx), do: on_talk(ctx)

  @impl true
  def on_talk(ctx) do
    if get_char_var(ctx, :event_umbala, 0) == 7 do
      warp(ctx, "um_in", 32, 71)
    else
      ctx
    end
  end
end
