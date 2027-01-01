defmodule Aesir.ZoneServer.Content.Npc.Merchants.Inn.InnEmployeeSammy do
  @moduledoc """
  Employee Sammy, receptionist of the west side Nenkaras inn in Prontera.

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
        x: 244,
        y: 135,
        dir: 2,
        sprite: 53,
        name: "Inn Employee",
        scope: :shared,
        unique_name: "Inn Employee#Sammy"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FInnmaid

  @impl true
  def on_talk(ctx) do
    {ctx, _} = FInnmaid.call(ctx, ["[Employee Sammy]", "Nenkaras", "prt_in", 238, 130])
    warp(ctx, "prt_in", 247, 104)
  end
end
