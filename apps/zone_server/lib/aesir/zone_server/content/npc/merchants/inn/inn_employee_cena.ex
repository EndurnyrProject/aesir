defmodule Aesir.ZoneServer.Content.Npc.Merchants.Inn.InnEmployeeCena do
  @moduledoc """
  Employee Cena, receptionist of Ifrit, the only inn in Geffen.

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
        map: "geffen_in",
        x: 70,
        y: 64,
        dir: 5,
        sprite: 53,
        name: "Inn Employee",
        scope: :shared,
        unique_name: "Inn Employee#Cena"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FInnmaid

  @impl true
  def on_talk(ctx) do
    {ctx, _} =
      FInnmaid.call(ctx, [
        "[Employee Cena]",
        "'Ifrit,' the only Inn in the city of Geffen.",
        "geffen_in",
        70,
        59
      ])

    warp(ctx, "geffen_in", 31, 31)
  end
end
