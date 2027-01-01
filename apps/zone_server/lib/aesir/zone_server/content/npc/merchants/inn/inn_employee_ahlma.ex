defmodule Aesir.ZoneServer.Content.Npc.Merchants.Inn.InnEmployeeAhlma do
  @moduledoc """
  Employee Ahlma, receptionist of the east side Nenkaras inn in Prontera.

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
        map: "prt_in",
        x: 61,
        y: 141,
        dir: 2,
        sprite: 53,
        name: "Inn Employee",
        scope: :shared,
        unique_name: "Inn Employee#Ahlma"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FInnmaid

  @impl true
  def on_talk(ctx) do
    {ctx, _} = FInnmaid.call(ctx, ["[Employee Ahlma]", "Nenkaras", "prt_in", 64, 136])
    warp(ctx, "prt_in", 60, 166)
  end
end
