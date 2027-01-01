defmodule Aesir.ZoneServer.Content.Npc.Merchants.Inn.InnMaidRilim do
  @moduledoc """
  Rilim, maid of the Al De Baran Inn.

  ## Behavior

  - Saves the respawn point at the inn.
  - Rents a room for 5,000 zeny, restoring all HP and SP before showing the guest in.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Darkchild
    - Playtester
    - kobra_k88
    - erKURITA
    - L0ne_W0lf
    - Samuray22
    - Kisuka
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "aldeba_in",
        x: 92,
        y: 58,
        dir: 5,
        sprite: 53,
        name: "Inn Maid",
        scope: :shared,
        unique_name: "Inn Maid#Rilim"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FInnmaid

  @impl true
  def on_talk(ctx) do
    {ctx, _} = FInnmaid.call(ctx, ["[Rilim]", "Al De Baran Inn", "aldeba_in", 92, 50])
    warp(ctx, "aldeba_in", 92, 112)
  end
end
