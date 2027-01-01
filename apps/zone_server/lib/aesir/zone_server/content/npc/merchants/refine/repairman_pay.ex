defmodule Aesir.ZoneServer.Content.Npc.Merchants.Refine.RepairmanPay do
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
        map: "payon",
        x: 143,
        y: 165,
        dir: 4,
        sprite: 88,
        name: "Repairman",
        scope: :shared,
        unique_name: "Repairman#pay"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.Repairmain

  @impl true
  def on_talk(ctx) do
    {ctx, _} = Repairmain.call(ctx, ["Repairman"])
    ctx
  end
end
