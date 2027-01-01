defmodule Aesir.ZoneServer.Content.Npc.Merchants.Refine.RepairmanAldeGld do
  @moduledoc """
  Repairs damaged gear.

  ## Behavior

  - Quotes 5,000 Zeny per item and checks the damage count again before charging.

  ## Credits

  - Original from rAthena, authors and contributors:
    - Syrus22, dafide18, Skotlex, Xantara, Masao, Euphy, Atemo and Lemongrass

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "alde_gld",
        x: 220,
        y: 152,
        dir: 4,
        sprite: 86,
        name: "Repairman",
        scope: :shared,
        unique_name: "Repairman#alde_gld"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.Repairmain

  @impl true
  def on_talk(ctx) do
    {ctx, _} = Repairmain.call(ctx, ["Repairman"])
    ctx
  end
end
