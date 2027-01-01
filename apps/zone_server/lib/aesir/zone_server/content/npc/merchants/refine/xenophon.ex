defmodule Aesir.ZoneServer.Content.Npc.Merchants.Refine.Xenophon do
  @moduledoc """
  Purifies rough ores.

  ## Behavior

  - Exchanges five rough stones for one Oridecon or Elunium.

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
      %{map: "alberta_in", x: 21, y: 63, dir: 5, sprite: 84, name: "Xenophon", scope: :shared}
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.Orimain

  @impl true
  def on_talk(ctx) do
    {ctx, _} = Orimain.call(ctx, ["Xenophon Zolotas"])
    ctx
  end
end
