defmodule Aesir.ZoneServer.Content.Npc.Warps.Dungeons.LhzDun.LhzDun51 do
  @moduledoc """
  Level-restricted passage to the third floor of the Lighthalzen laboratory.

  ## Behavior

  - Lets transcendent classes through from base level 90 and everyone else from base level 95.
  - Moves players below the requirement aside on the same floor, without a message.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Sara-chan
    - Lupus
    - Azazel
    - Justin84
    - Daegaladh
    - Poki#3
    - Vicious
    - MasterOfMuppets
    - Toms
    - L0ne_W0lf

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script warps/dungeons/lhz_dun.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "lhz_dun02",
        x: 149,
        y: 149,
        dir: 4,
        sprite: 45,
        name: "lhz_dun5-1",
        scope: :shared,
        trigger: {2, 2}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx), do: enter(ctx)

  @impl true
  def on_talk(ctx), do: enter(ctx)

  defp enter(ctx) do
    if base_level(ctx) < required_level(upper(ctx)),
      do: warp(ctx, "lhz_dun02", 145, 149),
      else: warp(ctx, "lhz_dun03", 140, 133)
  end

  defp required_level(1), do: 90
  defp required_level(_upper), do: 95
end
