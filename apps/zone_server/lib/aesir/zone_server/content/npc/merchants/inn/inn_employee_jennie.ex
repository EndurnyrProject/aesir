defmodule Aesir.ZoneServer.Content.Npc.Merchants.Inn.InnEmployeeJennie do
  @moduledoc """
  Employee Jennie, receptionist of the Fisherman Inn in Alberta.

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
        map: "alberta_in",
        x: 32,
        y: 142,
        dir: 3,
        sprite: 53,
        name: "Inn Employee",
        scope: :shared,
        unique_name: "Inn Employee#Jennie"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FInnmaid

  @impl true
  def on_talk(ctx) do
    {ctx, _} =
      FInnmaid.call(ctx, ["[Employee Jennie]", "'Fisherman Inn'!", "alberta_in", 26, 142])

    warp(ctx, "alberta_in", 18, 188)
  end
end
