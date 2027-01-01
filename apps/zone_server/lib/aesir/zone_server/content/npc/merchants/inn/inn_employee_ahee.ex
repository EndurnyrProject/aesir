defmodule Aesir.ZoneServer.Content.Npc.Merchants.Inn.InnEmployeeAhee do
  @moduledoc """
  Employee Ahee, receptionist of the Payon Inn.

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
        map: "payon_in01",
        x: 132,
        y: 62,
        dir: 5,
        sprite: 53,
        name: "Inn Employee",
        scope: :shared,
        unique_name: "Inn Employee#Ahee"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FInnmaid

  @impl true
  def on_talk(ctx) do
    {ctx, _} = FInnmaid.call(ctx, ["[Employee Ahee]", "Payon Inn", "payon_in01", 136, 61])
    warp(ctx, "payon_in01", 132, 11)
  end
end
