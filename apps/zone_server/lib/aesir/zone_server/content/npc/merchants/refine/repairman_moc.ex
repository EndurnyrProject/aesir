defmodule Aesir.ZoneServer.Content.Npc.Merchants.Refine.RepairmanMoc do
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
        map: "moc_ruins",
        x: 107,
        y: 94,
        dir: 4,
        sprite: 99,
        name: "Repairman",
        scope: :shared,
        unique_name: "Repairman#moc"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.Repairmain

  @impl true
  def on_talk(ctx) do
    {ctx, _} = Repairmain.call(ctx, ["Repairman"])
    ctx
  end
end
