defmodule Aesir.ZoneServer.Content.Npc.Merchants.Refine.Delight do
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
      %{map: "yuno_in01", x: 164, y: 27, dir: 4, sprite: 88, name: "Delight", scope: :shared}
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.Orimain

  @impl true
  def on_talk(ctx) do
    {ctx, _} = Orimain.call(ctx, ["Delight"])
    ctx
  end
end
