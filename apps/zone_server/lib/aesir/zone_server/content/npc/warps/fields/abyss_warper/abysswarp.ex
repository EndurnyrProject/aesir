defmodule Aesir.ZoneServer.Content.Npc.Warps.Fields.AbyssWarper.Abysswarp do
  @moduledoc """
  Temporary portal to the Abyss Lake dungeon, opened from the lake column.

  ## Behavior

  - Starts closed, opens for 30 seconds when the column triggers it, then closes again.
  - Opening it again while it is open restarts the 30 seconds.
  - Warps one player at a time; clicking it directly closes it.

  ## Credits

  - Original from rAthena, authors and Contributors
    - erKURITA
    - Nexon
    - Silent
    - Lupus
    - SinSloth
    - L0ne_W0lf

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "hu_fild05",
        x: 196,
        y: 210,
        dir: 1,
        sprite: 45,
        name: "AbyssWarp",
        scope: :shared,
        trigger: {2, 2}
      }
    ]

  @impl true
  def on_event("OnInit", ctx), do: disablenpc(ctx, "AbyssWarp")
  def on_event("OnTouch_", ctx), do: warp(ctx, "abyss_01", 260, 268)
  def on_event("OnWarp", ctx), do: ctx |> initnpctimer() |> enablenpc("AbyssWarp")
  def on_event("OnTimer30000", ctx), do: ctx |> stopnpctimer() |> disablenpc("AbyssWarp")

  @impl true
  def on_talk(ctx), do: disablenpc(ctx, "AbyssWarp")
end
