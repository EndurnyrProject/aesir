defmodule Aesir.ZoneServer.Content.Npc.Merchants.Inn.InnMaidReceptionist do
  @moduledoc """
  Receptionist of the Hugel Inn.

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
        map: "hu_in01",
        x: 246,
        y: 107,
        dir: 3,
        sprite: 53,
        name: "Inn Maid",
        scope: :shared,
        unique_name: "Inn Maid#Receptionist"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FInnmaid

  @impl true
  def on_talk(ctx) do
    {ctx, _} = FInnmaid.call(ctx, ["[Receptionist]", "Hugel Inn", "hu_in01", 263, 95])
    warp(ctx, "hu_in01", 267, 5)
  end
end
