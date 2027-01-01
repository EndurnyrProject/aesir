defmodule Aesir.ZoneServer.Content.Npc.Merchants.Refine.RepairmanJuno do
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
        map: "yuno_in01",
        x: 175,
        y: 28,
        dir: 3,
        sprite: 86,
        name: "Repairman",
        scope: :shared,
        unique_name: "Repairman#juno"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.Repairmain

  @impl true
  def on_talk(ctx) do
    {ctx, _} = Repairmain.call(ctx, ["Repairman"])
    ctx
  end
end
