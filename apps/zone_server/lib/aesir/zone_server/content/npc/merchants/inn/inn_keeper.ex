defmodule Aesir.ZoneServer.Content.Npc.Merchants.Inn.InnKeeper do
  @moduledoc """
  Annie, keeper of the Rachel Inn.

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
        map: "ra_in01",
        x: 376,
        y: 69,
        dir: 4,
        sprite: 931,
        name: "Inn Keeper",
        scope: :shared,
        unique_name: "Inn Keeper#Annie"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FInnmaid

  @impl true
  def on_talk(ctx) do
    {ctx, _} = FInnmaid.call(ctx, ["[Annie]", "Rachel Inn", "ra_in01", 375, 58])
    warp(ctx, "ra_in01", 384, 128)
  end
end
