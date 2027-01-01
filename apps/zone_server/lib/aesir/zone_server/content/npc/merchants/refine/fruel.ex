defmodule Aesir.ZoneServer.Content.Npc.Merchants.Refine.Fruel do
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
    spawn: [%{map: "lhz_in02", x: 281, y: 24, dir: 5, sprite: 84, name: "Fruel", scope: :shared}]

  alias Aesir.ZoneServer.Content.Npc.Functions.Orimain

  @impl true
  def on_talk(ctx) do
    {ctx, _} = Orimain.call(ctx, ["Fruel"])
    ctx
  end
end
